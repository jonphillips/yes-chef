import LLMClientKit
import SwiftUI
import UIKit
import YesChefCore

struct AISettingsView: View {
  @State private var model = AISettingsModel()
  @State private var isTaskPreferencesExpanded = false

  var body: some View {
    @Bindable var model = model

    Form {
      modelTierSection
      frontierModelsSection

      ForEach(model.providers) { provider in
        keySection(for: provider)
      }

      Section {
        StackedTextEditor(
          title: "Taste Profile",
          text: $model.tasteProfile,
          minHeight: 140
        )
      } footer: {
        Text("Shapes every AI reply unless it conflicts with the task rules.")
      }

      Section {
        DisclosureGroup(isExpanded: $isTaskPreferencesExpanded) {
          StackedTextEditor(
            title: "Chef It Up",
            text: $model.chefItUpPreference,
            minHeight: 90
          )
          StackedTextEditor(
            title: "Serve With",
            text: $model.serveWithPreference,
            minHeight: 90
          )
          StackedTextEditor(
            title: "Make-ahead & Prep Plans",
            text: $model.makeAheadPrepPlanPreference,
            minHeight: 90
          )
          StackedTextEditor(
            title: "Complements",
            text: $model.complementsPreference,
            minHeight: 90
          )
          StackedTextEditor(
            title: "Capture to Note",
            text: $model.captureToNotePreference,
            minHeight: 110
          )
          StackedTextEditor(
            title: "Reader Feedback",
            text: $model.readerFeedbackPreference,
            minHeight: 90
          )
        } label: {
          Label("Per-task Preferences", systemImage: "slider.horizontal.3")
        }
      } footer: {
        Text("Optional preferences for judgment tasks. The app's task prompts stay fixed.")
      }

      Section {
        Button {
          model.savePreferencesButtonTapped()
        } label: {
          Label("Save Preferences", systemImage: "square.and.arrow.down")
        }
        .disabled(!model.hasUnsavedPreferenceChanges || model.hasInvalidCustomModel)
      }

      Section {
        Button {
          UIPasteboard.general.string = AIHandoffReturnContract.projectInstructions
        } label: {
          Label("Copy Project Instructions", systemImage: "doc.on.doc")
        }
        Button {
          UIPasteboard.general.string = RecipeJSONLDContract.projectSource
        } label: {
          Label("Copy Recipe Contract Source", systemImage: "doc.on.doc")
        }
      } header: {
        Text("External Handoff")
      } footer: {
        Text("Paste these into the shared Yes Chef project’s custom instructions. Returned handoffs confirm the version automatically.")
      }
    }
    .navigationTitle("AI")
    .onAppear { model.onAppear() }
    .task(id: model.catalogRevision) { await model.loadCatalogs() }
    .alert(
      "AI Settings Error",
      isPresented: $model.isShowingError,
      actions: {
        Button("OK", role: .cancel) {}
      },
      message: {
        if let errorMessage = model.errorMessage {
          Text(errorMessage)
        }
      }
    )
  }

  private var modelTierSection: some View {
    Section {
      Label {
        VStack(alignment: .leading, spacing: 2) {
          Text("On-device")
          Text("Private and offline. Always available.")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
      } icon: {
        Image(systemName: "iphone")
          .foregroundStyle(.green)
      }

      ForEach(model.providers) { provider in
        Label {
          VStack(alignment: .leading, spacing: 2) {
            Text("Frontier (\(provider.displayName))")
            Text(
              model.hasStoredKey(provider)
                ? "Enabled with your key. Sends recipe context off device."
                : "Add your key below to enable. Off until then."
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
          }
        } icon: {
          Image(systemName: "network")
            .foregroundStyle(model.hasStoredKey(provider) ? .blue : .secondary)
        }
      }
    } header: {
      Text("Model tiers")
    } footer: {
      Text(
        "Each frontier provider uses your own API key, stored in iCloud Keychain. "
          + "Configure more than one to switch providers per conversation."
      )
    }
  }

  private var frontierModelsSection: some View {
    Section {
      ForEach(model.providers) { provider in
        Picker(provider.displayName, selection: modelSourceBinding(for: provider)) {
          Text("Default (\(model.catalogs[provider]?.first { $0.id == provider.defaultModel }?.displayName ?? provider.defaultModel))").tag(FrontierModelSelection.defaultModel)
          ForEach(model.catalogs[provider] ?? []) { item in
            Text(item.displayName).tag(FrontierModelSelection.listed(item.id))
          }
          Text("Custom model ID").tag(FrontierModelSelection.custom)
        }

        if model.selection(for: provider) == .custom {
          TextField(
            "Custom \(provider.displayName) model ID",
            text: customModelBinding(for: provider)
          )
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
        }

        if model.failedCatalogs.contains(provider) {
          Text("Couldn't load the model list.")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        let notice = model.modelNotice(for: provider)
        if let newer = notice.newer {
          HStack {
            Text("\(newer.displayName) is newer.")
            Spacer()
            Button("Use it") { model.select(.listed(newer.id), for: provider) }
              .buttonStyle(.borderless)
          }
          .font(.footnote)
        }
        if let retiring = notice.retiring {
          if let date = retiring.retiresAt {
            Text("Being retired on \(date.formatted(date: .abbreviated, time: .omitted)).")
              .font(.footnote)
          } else {
            Text("Being retired.").font(.footnote)
          }
        }
      }
    } header: {
      Text("Frontier models")
    } footer: {
      Text("Use the provider default unless you have a specific compatible model ID to use with your own API key.")
    }
  }

  private func keySection(for provider: FrontierProvider) -> some View {
    Section {
      SecureField(Self.placeholder(for: provider), text: keyBinding(for: provider))
        .textContentType(.password)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .privacySensitive()

      if let preview = model.keyPreview(for: provider) {
        LabeledContent("Stored") {
          Text(preview)
            .monospaced()
            .foregroundStyle(.secondary)
        }
      }

      Button {
        model.save(provider)
      } label: {
        Label("Save Key", systemImage: "key")
      }
      .disabled(!model.canSave(provider))

      if model.hasStoredKey(provider) {
        Button(role: .destructive) {
          model.clear(provider)
        } label: {
          Label("Clear Key", symbol: .delete)
        }
      }
    } header: {
      Text("\(provider.displayName) API key")
    } footer: {
      Text(
        model.hasStoredKey(provider)
          ? "A key is stored on this device. Saving a new one replaces it."
          : "Stored in iCloud Keychain and used only for direct frontier model calls from this device."
      )
    }
  }

  private func keyBinding(for provider: FrontierProvider) -> Binding<String> {
    Binding(
      get: { model.keyInput(for: provider) },
      set: { model.setKeyInput($0, for: provider) }
    )
  }

  private func modelSourceBinding(for provider: FrontierProvider) -> Binding<FrontierModelSelection> {
    Binding(
      get: { model.selection(for: provider) },
      set: { model.select($0, for: provider) }
    )
  }

  private func customModelBinding(for provider: FrontierProvider) -> Binding<String> {
    Binding(
      get: { model.configuredModel(for: provider) },
      set: { model.setCustomModel($0, for: provider) }
    )
  }

  private static func placeholder(for provider: FrontierProvider) -> String {
    switch provider {
    case .anthropic: "sk-ant-..."
    case .openai: "sk-..."
    }
  }
}
