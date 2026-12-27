import CustomDump
import Dependencies
import Foundation
import Testing
import YesChefCore

extension RecipeCoreTests {
  @Suite
  struct WebRecipeCaptureHygieneTests {
    @Test
    func jsonLDEntitiesDecodeAfterParsing() {
      let html = #"""
        <script type="application/ld+json">
        {"@type":"Recipe","name":"Cook’s &amp; &quot;Soup&quot;",
         "description":"AT&T at https://example.com/?a=1&copy=2",
         "image":"https://example.com/photo.jpg?a=1&copy&b=2",
         "recipeIngredient":["1&nbsp;cup flour"],"recipeInstructions":["Bake at 350&#176;F."]}
        </script>
        """#
      let page = WebRecipePageParser.parse(html: html, sourceURL: nil)
      expectNoDifference(page.title, "Cook’s & \"Soup\"")
      expectNoDifference(page.summary, "AT&T at https://example.com/?a=1&copy=2")
      expectNoDifference(page.ingredientSections.flatMap(\.lines), ["1 cup flour"])
      expectNoDifference(page.instructionSections.flatMap(\.steps), ["Bake at 350°F."])
      expectNoDifference(page.imageURLs.map(\.absoluteString), ["https://example.com/photo.jpg?a=1&copy&b=2"])
    }

    @Test
    func salvagedJSONLDEntitiesDecodeOnceOnPaste() async throws {
      let html = #"""
        {“@type”:“Recipe”,“name”:“Fish &amp; Chips”,“recipeIngredient”:[“1 cup flour”],
         “recipeInstructions”:[“Mix &amp;amp; stir.”]}
        """#
      let result = try await withDependencies {
        $0.recipeExtractionClient = .testValue
      } operation: {
        try await CreateRecipeExtraction.extract(text: html)
      }
      expectNoDifference(result.title, "Fish & Chips")
      expectNoDifference(result.instructionSections.flatMap(\.steps), ["Mix &amp; stir."])
    }

    @Test
    func httpsUpgradeOnlyChangesHTTP() throws {
      let http = try #require(URL(string: "http://example.com/a?q=1#part"))
      let https = try #require(URL(string: "https://example.com/a?q=1#part"))
      let other = try #require(URL(string: "ftp://example.com/a"))
      expectNoDifference(WebRecipeCaptureClient.httpsUpgraded(http), https)
      expectNoDifference(WebRecipeCaptureClient.httpsUpgraded(https), https)
      expectNoDifference(WebRecipeCaptureClient.httpsUpgraded(other), other)
    }

    @Test
    func latin1DecodesWindowsQuotesAndFallsBackForUndefinedBytes() throws {
      let url = try #require(URL(string: "https://example.com"))
      let response = try #require(HTTPURLResponse(
        url: url, statusCode: 200, httpVersion: "HTTP/1.1",
        headerFields: ["Content-Type": "text/html; charset=iso-8859-1"]
      ))
      expectNoDifference(WebRecipeCaptureClient.decodedHTML(data: Data([0x93, 0x78, 0x94]), response: response), "“x”")
      expectNoDifference(WebRecipeCaptureClient.decodedHTML(data: Data([0x81]), response: response), "\u{81}")
    }
  }
}
