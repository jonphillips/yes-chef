import CustomDump
import Dependencies
import Foundation
import LLMClientKit
import Synchronization
import Testing
import YesChefCore

extension RecipeCoreTests {
  @Suite
  struct ReaderFeedbackCurationTests {
    @Test
    func parseKeepsAtomicPointsWithProvenanceAndDropsMalformedItems() throws {
      let tips = try ReaderFeedbackCurationClient.parseJSONReturnReportingErrors(
        """
        [
          {
            "text": "Bake it on the lower rack so the bottom browns before the topping burns.",
            "kind": "consensusDistilled",
            "supportCount": 2,
            "commentNumbers": [1, 3]
          },
          {"text": "  "},
          {
            "text": "Bake it on the lower rack so the bottom browns before the topping burns.",
            "supportCount": 1,
            "commentNumbers": [1]
          },
          {
            "text": "Rest the dough overnight; same-day dough spread too much.",
            "kind": "singularPreserved",
            "commentNumbers": [2]
          }
        ]
        """,
        comments: [
          RawComment(text: "Lower rack gave me a browned bottom.", helpfulCount: 12),
          RawComment(text: "Same-day dough spread; overnight rest fixed it.", helpfulCount: 7),
          RawComment(text: "Another vote for the lower rack.", helpfulCount: 3),
        ]
      )

      expectNoDifference(
        tips,
        [
          ReaderFeedbackTip(
            text: "Bake it on the lower rack so the bottom browns before the topping burns.",
            provenanceKind: .consensusDistilled,
            supportCount: 2,
            backingComments: [
              ReaderFeedbackBackingComment(commentNumber: 1, text: "Lower rack gave me a browned bottom.", helpfulCount: 12),
              ReaderFeedbackBackingComment(commentNumber: 3, text: "Another vote for the lower rack.", helpfulCount: 3),
            ]
          ),
          ReaderFeedbackTip(
            text: "Rest the dough overnight; same-day dough spread too much.",
            provenanceKind: .singularPreserved,
            supportCount: 1,
            backingComments: [
              ReaderFeedbackBackingComment(
                commentNumber: 2,
                text: "Same-day dough spread; overnight rest fixed it.",
                helpfulCount: 7
              )
            ]
          ),
        ]
      )
    }

    @Test
    func pastedJSONUsesTheSameTipContractAsConfiguredModelCuration() throws {
      let comments = [
        RawComment(text: "Same-day dough spread; overnight rest fixed it.", helpfulCount: 7),
        RawComment(text: "Lower rack gave me a browned bottom.", helpfulCount: 12),
        RawComment(text: "Another vote for the lower rack.", helpfulCount: 3),
      ]
      let result = """
      [
        {
          "text": "Bake it on the lower rack so the bottom browns before the topping burns.",
          "kind": "consensusDistilled",
          "supportCount": 2,
          "commentNumbers": [1, 3]
        },
        {
          "text": "Rest the dough overnight; same-day dough spread too much.",
          "kind": "singularPreserved",
          "supportCount": 1,
          "commentNumbers": [2]
        }
      ]
      """

      let onboard = try ReaderFeedbackCurationClient.parseJSONReturnReportingErrors(
        result,
        comments: ReaderFeedbackCurationClient.preparedComments(comments)
      )
      let pasted = AIHandoffReturn.readerFeedbackReturn(from: result, comments: comments)

      expectNoDifference(pasted.tips, onboard)
      expectNoDifference(pasted.unparsedLines, [])
    }

    @Test
    func pastedHandoffWithTypographicJSONQuotesPreservesCurationProvenance() {
      let returned = AIHandoffReturn.readerFeedbackReturn(
        from: """
        YC-HANDOFF: 5D7A4A74-D38B-4CFB-94DE-8E97763E8B49
        YC-CONTRACT: v3
        [
          {
            “text”: “Brown the tofu, then return it only to coat and warm through.”,
            “kind”: “consensusDistilled”,
            “supportCount”: 2,
            “commentNumbers”: [1, 2]
          }
        ]
        """,
        comments: [
          RawComment(text: "Browned tofu stays intact.", helpfulCount: 9),
          RawComment(text: "Reduce the sauce before returning tofu.", helpfulCount: 4),
        ]
      )

      expectNoDifference(
        returned.tips,
        [
          ReaderFeedbackTip(
            text: "Brown the tofu, then return it only to coat and warm through.",
            provenanceKind: .consensusDistilled,
            supportCount: 2,
            backingComments: [
              ReaderFeedbackBackingComment(
                commentNumber: 1,
                text: "Browned tofu stays intact.",
                helpfulCount: 9
              ),
              ReaderFeedbackBackingComment(
                commentNumber: 2,
                text: "Reduce the sauce before returning tofu.",
                helpfulCount: 4
              ),
            ]
          )
        ]
      )
      expectNoDifference(returned.unparsedLines, [])
    }

    @Test
    func handoffPromptRequestsLabeledLinesAfterTheTransportHeaders() {
      let prompt = ReaderFeedbackCurationClient.handoffPrompt(
        comments: [RawComment(text: "A lower rack browned the bottom well.", helpfulCount: 9)],
        sourceURL: URL(string: "https://cooking.nytimes.com/recipes/example"),
        preference: "Prefer concise tips."
      )

      #expect(prompt.contains("Tip:"))
      #expect(prompt.contains("Comments:"))
      #expect(prompt.contains("No tips"))
      #expect(!prompt.contains("JSON"))
      #expect(!prompt.contains("commentNumbers"))
    }

    @Test
    func legacyTipLinesRemainAvailableWithSingleCommentFallback() {
      let returned = AIHandoffReturn.readerFeedbackReturn(
        from: """
        Tip: Salt and drain the cucumbers before dressing them.
        Tip: Use two garlic cloves for a more pronounced flavor.
        """
      )

      expectNoDifference(
        returned.tips,
        [
          ReaderFeedbackTip(text: "Salt and drain the cucumbers before dressing them."),
          ReaderFeedbackTip(text: "Use two garlic cloves for a more pronounced flavor."),
        ]
      )
      expectNoDifference(returned.unparsedLines, [])
    }

    @Test
    func liveClientUsesConfiguredFrontierProviderAndHighEffort() async throws {
      let recorder = ReaderFeedbackModelRequestRecorder()
      let callRecords = ModelCallRecordCollector()

      try await withDependencies {
        $0.apiKeyStore = readerFeedbackAPIKeyStore([.openai: "sk-openai"])
        $0.recipeChatProviderPreference = RecipeChatProviderPreference(
          current: { .openai },
          set: { _ in }
        )
        $0.modelClient = StubModelClient { request in
          await recorder.append(request)
          return ModelResponse(
            text: """
              {"tips": [
                {
                  "text": "Toast the spices briefly before adding the tomatoes.",
                  "kind": "consensusDistilled",
                  "supportCount": 2,
                  "commentNumbers": [1, 2]
                }
              ]}
              """,
            responseFormatStatus: .structured
          )
        }
        $0.modelCallRecordSink = .inMemory(callRecords)
      } operation: {
        let tips = try await ReaderFeedbackCurationClient.liveValue(
          comments: [
            RawComment(text: "My sauce was flat until I toasted the spices first.", helpfulCount: 18),
            RawComment(text: "Toasting the spice mix made it bloom.", helpfulCount: 9),
            RawComment(text: "   ", helpfulCount: 99),
          ],
          sourceURL: URL(string: "https://cooking.nytimes.com/recipes/example")
        )

        expectNoDifference(
          tips,
          [
            ReaderFeedbackTip(
              text: "Toast the spices briefly before adding the tomatoes.",
              provenanceKind: .consensusDistilled,
              supportCount: 2,
              backingComments: [
                ReaderFeedbackBackingComment(
                  commentNumber: 1,
                  text: "My sauce was flat until I toasted the spices first.",
                  helpfulCount: 18
                ),
                ReaderFeedbackBackingComment(
                  commentNumber: 2,
                  text: "Toasting the spice mix made it bloom.",
                  helpfulCount: 9
                ),
              ]
            )
          ]
        )
      }

      let request = try #require(await recorder.first())
      expectNoDifference(request.tier, .frontier(.openai))
      expectNoDifference(request.reasoningEffort, .high)
      expectNoDifference(request.maxTokens, 32_768)
      expectNoDifference(request.promptPreferenceKey, AIPromptPreferenceKind.readerFeedback.rawValue)
      #expect(request.messages.first?.text.contains("helpful count: 18") == true)
      #expect(request.messages.first?.text.contains("helpful count: 9") == true)
      #expect(request.messages.first?.text.contains("99") == false)
      #expect(request.system?.contains("Synthesize within one point") == true)
      #expect(request.system?.contains("Return ONLY strict JSON") == true)
      let recordedCalls = await callRecords.records()
      #expect(
        request.responseFormat == .jsonSchema(
          name: "reader_feedback_tips",
          schema: [
            "type": "object",
            "properties": [
              "tips": [
                "type": "array",
                "items": [
                  "type": "object",
                  "properties": [
                    "text": ["type": "string"],
                    "kind": ["type": "string", "enum": ["consensusDistilled", "singularPreserved"]],
                    "supportCount": ["type": "integer"],
                    "commentNumbers": ["type": "array", "items": ["type": "integer"]],
                  ],
                  "required": ["text", "kind", "supportCount", "commentNumbers"],
                  "additionalProperties": .bool(false),
                ],
              ]
            ],
            "required": ["tips"],
            "additionalProperties": .bool(false),
          ]
        )
      )
      #expect(recordedCalls.first?.responseFormatAttached == true)
      #expect(recordedCalls.first?.responseFormatOutcome == .structuredHit)
      expectNoDifference(recordedCalls.first?.tierResolution, .configuredPreferences)
      expectNoDifference(
        recordedCalls.first?.contextLayers,
        ModelCallContextLayers(included: [.readerComments], omitted: [.tasteProfile])
      )
    }

    @Test
    func liveClientCapsPromptToMostHelpfulComments() async throws {
      let recorder = ReaderFeedbackModelRequestRecorder()

      try await withDependencies {
        $0.apiKeyStore = readerFeedbackAPIKeyStore([.openai: "sk-openai"])
        $0.recipeChatProviderPreference = RecipeChatProviderPreference(
          current: { .openai },
          set: { _ in }
        )
        $0.modelClient = StubModelClient { request in
          await recorder.append(request)
          return ModelResponse(text: "[]")
        }
      } operation: {
        let comments = (1...45).map {
          RawComment(text: "Reader tip number \($0).", helpfulCount: $0)
        }
        _ = try await ReaderFeedbackCurationClient.liveValue(
          comments: comments,
          sourceURL: URL(string: "https://cooking.nytimes.com/recipes/example")
        )
      }

      let prompt = try #require(await recorder.first()).messages.first?.text ?? ""
      // Only the 40 most-helpful (helpfulCount 6...45) survive; the five weakest drop.
      let renderedCount = prompt.components(separatedBy: "helpful count:").count - 1
      expectNoDifference(renderedCount, 40)
      #expect(prompt.contains("Reader tip number 45."))
      #expect(prompt.contains("Reader tip number 1.") == false)
    }

    @Test
    func liveClientRefusesTheOnDeviceTierForStrictCuration() async throws {
      await withDependencies {
        $0.recipeChatTierPreference = RecipeChatTierPreference(
          current: { false },
          set: { _ in }
        )
      } operation: {
        await #expect(throws: ModelTierResolutionError.frontierRequired) {
          _ = try await ReaderFeedbackCurationClient.liveValue(
            comments: [RawComment(text: "Use a wide skillet.", helpfulCount: 1)],
            sourceURL: nil
          )
        }
      }
    }

    @Test
    func liveClientSurfacesTruncatedResponses() async throws {
      await withDependencies {
        $0.apiKeyStore = readerFeedbackAPIKeyStore([.anthropic: "sk-anthropic"])
        $0.modelClient = StubModelClient { _ in
          ModelResponse(text: #"[]"#, stopReason: "length")
        }
      } operation: {
        await #expect(throws: ReaderFeedbackCurationError.responseTruncated) {
          _ = try await ReaderFeedbackCurationClient.liveValue(
            comments: [RawComment(text: "Use less honey.", helpfulCount: 4)],
            sourceURL: nil
          )
        }
      }
    }

    @Test
    func parsedPageBundleWritesAcceptedReaderFeedbackNotes() throws {
      var uuids = SampleUUIDSequence(start: 9_100)
      let now = Date(timeIntervalSinceReferenceDate: 802_200_000)
      let bundle = try ParsedRecipePage(
        title: "Tomato Pasta",
        ingredientSections: [ParsedRecipeIngredientSection(lines: ["1 pound tomatoes"])],
        instructionSections: [ParsedRecipeInstructionSection(steps: ["Cook the sauce."])],
        readerFeedbackBlocks: [
          ParsedRecipeReaderFeedbackBlock(text: "Use a wide skillet so the sauce reduces quickly."),
          ParsedRecipeReaderFeedbackBlock(text: "  "),
          ParsedRecipeReaderFeedbackBlock(text: "Add basil off heat so it stays bright."),
        ],
        capturedAt: now
      )
      .makeRecipeBundle(now: now, uuid: { uuids.next() })

      expectNoDifference(bundle.recipeNotes.map(\.noteType), [.readerFeedback, .readerFeedback])
      expectNoDifference(
        bundle.recipeNotes.map(\.text),
        [
          "Use a wide skillet so the sauce reduces quickly.",
          "Add basil off heat so it stays bright.",
        ]
      )
    }
  }
}

func readerFeedbackAPIKeyStore(_ keys: [FrontierProvider: String]) -> APIKeyStore {
  let storage = Mutex(keys)
  return APIKeyStore(
    read: { provider in storage.withLock { $0[provider] } },
    write: { provider, key in storage.withLock { $0[provider] = key } }
  )
}

private actor ReaderFeedbackModelRequestRecorder {
  private var requests: [ModelRequest] = []

  func append(_ request: ModelRequest) {
    requests.append(request)
  }

  func first() -> ModelRequest? {
    requests.first
  }
}
