import Dependencies
import Foundation

public struct WebRecipeCaptureDraft: Equatable, Sendable {
  public var page: ParsedRecipePage
  public var usedRenderedFallback: Bool
  public var capturedInBrowser: Bool
  public var adoptedTagNames: [String]

  public init(
    page: ParsedRecipePage,
    usedRenderedFallback: Bool = false,
    capturedInBrowser: Bool = false,
    adoptedTagNames: [String] = []
  ) {
    self.page = page
    self.usedRenderedFallback = usedRenderedFallback
    self.capturedInBrowser = capturedInBrowser
    self.adoptedTagNames = adoptedTagNames
  }

  public var isUsable: Bool {
    !page.isEmpty
  }
}

public struct WebRecipeSharePayload: Equatable, Sendable {
  public var sourceURL: URL?
  public var renderedHTML: String?

  public init(sourceURL: URL?, renderedHTML: String?) {
    self.sourceURL = sourceURL
    self.renderedHTML = renderedHTML
  }
}

public enum WebRecipeCaptureClientError: Error, Equatable, LocalizedError, Sendable {
  case invalidHTTPStatus(Int)
  case imageTooLarge(maxBytes: Int)
  case missingHTTPResponse
  case unimplementedFetch

  public var errorDescription: String? {
    switch self {
    case let .invalidHTTPStatus(statusCode):
      "Could not fetch that recipe page (HTTP \(statusCode))."
    case let .imageTooLarge(maxBytes):
      "That recipe image is too large to import (maximum \(maxBytes) bytes)."
    case .missingHTTPResponse:
      "Could not read a valid response from that recipe page."
    case .unimplementedFetch:
      "Recipe page fetching is not configured."
    }
  }
}

public struct WebRecipeCaptureClient: Sendable {
  public var fetchHTML: @Sendable (URL) async throws -> String
  public var renderHTML: @Sendable (URL) async throws -> String?
  public var fetchImageData: @Sendable (URL) async throws -> Data

  public init(
    fetchHTML: @escaping @Sendable (URL) async throws -> String,
    renderHTML: @escaping @Sendable (URL) async throws -> String?,
    fetchImageData: @escaping @Sendable (URL) async throws -> Data = { _ in
      throw WebRecipeCaptureClientError.unimplementedFetch
    }
  ) {
    self.fetchHTML = fetchHTML
    self.renderHTML = renderHTML
    self.fetchImageData = fetchImageData
  }

  public func capture(
    url: URL,
    capturedAt: Date
  ) async throws -> WebRecipeCaptureDraft {
    let fetchedHTML = try await fetchHTML(url)
    let provenanceURL = URLProvenanceNormalization.strippingTrackingParametersAndFragment(from: url)
    var page = WebRecipePageParser.parse(html: fetchedHTML, sourceURL: provenanceURL, capturedAt: capturedAt)
    var usedRenderedFallback = false

    if page.isEmpty, let renderedHTML = try await renderHTML(url), !renderedHTML.isEmpty {
      page = WebRecipePageParser.parse(html: renderedHTML, sourceURL: provenanceURL, capturedAt: capturedAt)
      usedRenderedFallback = true
    }

    return WebRecipeCaptureDraft(page: page, usedRenderedFallback: usedRenderedFallback)
  }

  public func browserCapture(
    html: String,
    sourceURL: URL?,
    capturedAt: Date
  ) -> WebRecipeCaptureDraft {
    WebRecipeCaptureDraft(
      page: WebRecipePageParser.parse(
        html: html,
        sourceURL: URLProvenanceNormalization.strippingTrackingParametersAndFragment(from: sourceURL),
        capturedAt: capturedAt
      ),
      capturedInBrowser: true
    )
  }

  /// Adds the model-backed third rung only after deterministic parsing reports a
  /// recipe gap. The synchronous browser path stays synchronous; app callers
  /// choose to await this uniform post-capture step while the share extension
  /// simply never invokes it.
  public func escalate(draft: WebRecipeCaptureDraft) async throws -> WebRecipeCaptureDraft {
    try await extract(draft: draft, forcingExtraction: false)
  }

  /// Re-runs extraction from the retained HTML without refetching the page.
  public func reextract(draft: WebRecipeCaptureDraft) async throws -> WebRecipeCaptureDraft {
    try await extract(draft: draft, forcingExtraction: true)
  }

  public func hydrateHeroImage(in draft: WebRecipeCaptureDraft) async -> WebRecipeCaptureDraft {
    guard let heroURL = draft.page.imageURLs.first, draft.page.processedImages[heroURL] == nil else {
      return draft
    }

    var hydratedDraft = draft
    do {
      let data = try await fetchImageData(heroURL)
      let sourcePath = heroURL.lastPathComponent.isEmpty
        ? heroURL.absoluteString
        : heroURL.lastPathComponent
      hydratedDraft.page.processedImages[heroURL] = RecipePhotoProcessor.process(
        sourceData: data,
        sourcePath: sourcePath,
        kind: .hero
      )
    } catch {
      return draft
    }
    return hydratedDraft
  }

  private func extract(
    draft: WebRecipeCaptureDraft,
    forcingExtraction: Bool
  ) async throws -> WebRecipeCaptureDraft {
    guard forcingExtraction
      || draft.page.warnings.contains(.noIngredients)
      || draft.page.warnings.contains(.noInstructions)
    else { return draft }

    guard let structuredPageText = RecipeStructuredTextSerializer.serialize(
      html: draft.page.originalHTML,
      sourceURL: draft.page.sourceURL
    ) else {
      throw RecipeExtractionError.emptyRecipe
    }
    @Dependency(\.recipeExtractionClient) var recipeExtractionClient
    let extraction = try await recipeExtractionClient(text: structuredPageText)
    var escalatedDraft = draft
    escalatedDraft.page = WebRecipePageParser.merging(draft.page, with: extraction)
    return escalatedDraft
  }

  public func capture(
    sharePayload payload: WebRecipeSharePayload,
    capturedAt: Date
  ) async throws -> WebRecipeCaptureDraft {
    if let renderedHTML = payload.renderedHTML,
       !renderedHTML.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      return WebRecipeCaptureDraft(
        page: WebRecipePageParser.parse(
          html: renderedHTML,
          sourceURL: URLProvenanceNormalization.strippingTrackingParametersAndFragment(from: payload.sourceURL),
          capturedAt: capturedAt
        )
      )
    }

    guard let sourceURL = payload.sourceURL else {
      throw WebRecipeSharePayloadError.missingURL
    }
    return try await capture(url: sourceURL, capturedAt: capturedAt)
  }

  /// Upgrade cleartext links at the network boundary while retaining the shared source URL.
  public static func httpsUpgraded(_ url: URL) -> URL {
    guard url.scheme?.lowercased() == "http",
      var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    else { return url }
    components.scheme = "https"
    return components.url ?? url
  }

  public static func decodedHTML(data: Data, response: URLResponse) -> String {
    if let encodingName = response.textEncodingName ?? contentTypeCharset(response),
       let encoding = stringEncoding(named: encodingName)
    {
      if encoding == .isoLatin1, let html = String(data: data, encoding: .windowsCP1252) {
        return html
      }
      if let html = String(data: data, encoding: encoding) { return html }
    }
    return String(decoding: data, as: UTF8.self)
  }

  private static func contentTypeCharset(_ response: URLResponse) -> String? {
    guard let httpResponse = response as? HTTPURLResponse else { return nil }
    for (field, value) in httpResponse.allHeaderFields {
      guard
        String(describing: field).localizedCaseInsensitiveCompare("Content-Type") == .orderedSame,
        let contentType = value as? String
      else { continue }
      for component in contentType.split(separator: ";").dropFirst() {
        let pieces = component.split(separator: "=", maxSplits: 1).map {
          $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard pieces.count == 2, pieces[0].localizedCaseInsensitiveCompare("charset") == .orderedSame else {
          continue
        }
        return pieces[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
      }
    }
    return nil
  }

  private static func stringEncoding(named name: String) -> String.Encoding? {
    let normalized = name
      .trimmingCharacters(in: CharacterSet(charactersIn: "\"'").union(.whitespacesAndNewlines))
      .lowercased()
    switch normalized {
    case "utf-8", "utf8":
      return .utf8
    case "iso-8859-1", "iso_8859-1", "latin1", "latin-1", "iso-latin-1":
      return .isoLatin1
    case "windows-1252", "cp1252":
      return .windowsCP1252
    default:
      let cfEncoding = CFStringConvertIANACharSetNameToEncoding(normalized as CFString)
      guard cfEncoding != kCFStringEncodingInvalidId else { return nil }
      return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding))
    }
  }
}

public enum WebRecipeSharePayloadError: Error, Equatable, LocalizedError, Sendable {
  case missingURL

  public var errorDescription: String? {
    switch self {
    case .missingURL:
      "The shared item did not include a recipe page URL."
    }
  }
}

extension WebRecipeCaptureClient: DependencyKey {
  private static let maxImageResponseBytes = 12 * 1_024 * 1_024

  public static var liveValue: Self {
    Self(
      fetchHTML: { url in
        var request = URLRequest(url: httpsUpgraded(url))
        request.setValue(
          "Mozilla/5.0 AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
          forHTTPHeaderField: "User-Agent"
        )
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
          throw WebRecipeCaptureClientError.missingHTTPResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
          throw WebRecipeCaptureClientError.invalidHTTPStatus(httpResponse.statusCode)
        }
        return Self.decodedHTML(data: data, response: response)
      },
      renderHTML: { _ in nil },
      fetchImageData: { url in
        var request = URLRequest(url: httpsUpgraded(url))
        request.setValue(
          "Mozilla/5.0 AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
          forHTTPHeaderField: "User-Agent"
        )
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
          throw WebRecipeCaptureClientError.missingHTTPResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
          throw WebRecipeCaptureClientError.invalidHTTPStatus(httpResponse.statusCode)
        }
        try Self.validateImageContentLength(response, maxBytes: maxImageResponseBytes)
        var data = Data()
        if response.expectedContentLength > 0 {
          data.reserveCapacity(Int(min(response.expectedContentLength, Int64(maxImageResponseBytes))))
        }
        for try await byte in bytes {
          data.append(byte)
          guard data.count <= maxImageResponseBytes else {
            throw WebRecipeCaptureClientError.imageTooLarge(maxBytes: maxImageResponseBytes)
          }
        }
        return data
      }
    )
  }

  static func validateImageContentLength(_ response: URLResponse, maxBytes: Int) throws {
    let expectedContentLength = response.expectedContentLength
    guard expectedContentLength == -1
      || expectedContentLength <= Int64(maxBytes)
    else {
      throw WebRecipeCaptureClientError.imageTooLarge(maxBytes: maxBytes)
    }
  }

  public static var testValue: Self {
    Self(
      fetchHTML: { _ in throw WebRecipeCaptureClientError.unimplementedFetch },
      renderHTML: { _ in nil },
      fetchImageData: { _ in throw WebRecipeCaptureClientError.unimplementedFetch }
    )
  }
}

extension DependencyValues {
  public var webRecipeCaptureClient: WebRecipeCaptureClient {
    get { self[WebRecipeCaptureClient.self] }
    set { self[WebRecipeCaptureClient.self] = newValue }
  }
}

extension RecipeRepository {
  @discardableResult
  public static func importCapturedRecipe(
    _ draft: WebRecipeCaptureDraft,
    acceptedLabelSuggestions: [SuggestedLabel] = [],
    in db: Database,
    now: Date,
    uuid: () -> UUID
  ) throws -> RecipeImportBundleResult {
    let bundle = try draft.page.makeRecipeBundle(now: now, uuid: uuid)
    var adoptedBundle = bundle
    adoptedBundle.tagNames = draft.adoptedTagNames
    let result = try importBundle(adoptedBundle, in: db, now: now, uuid: uuid)
    try reconcileSuggestedLabels(
      acceptedLabelSuggestions,
      recipeID: result.recipeID,
      in: db,
      now: now,
      uuid: uuid
    )
    return result
  }
}
