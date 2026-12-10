// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Xu Zhiping. All rights reserved.
// See LICENSING.md for the scope of original and third-party code.

import SwiftUI

struct AINanoBananaSheet: View {
    @Bindable var session: EditorSession
    @Bindable private var settings = AISettingsController.shared
    let action: AINanoBananaAction
    @State private var target = ""
    @State private var details = ""
    @State private var references: [AIReferenceImage] = []
    @State private var upscaleResolution = "2K"

    private var hasSelection: Bool { session.selection?.isEmpty == false }
    private var canApply: Bool {
        settings.selectedModel.supportsNanoBananaEditing && settings.credentials.hasAPIKey && !session.isGeneratingAI
            && (action.usesWholeCanvas && !action.needsTarget || (!action.needsTarget && hasSelection) || !target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            && (!action.needsDetails || !details.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label(action.title, systemImage: action.symbol).font(.title2.weight(.semibold))
            Text("Nano Banana 3").font(.callout).foregroundStyle(.secondary)
            if !settings.credentials.hasAPIKey {
                Text("Add your API key in AI Settings before editing.").foregroundStyle(.orange)
            }
            if action != .decompose && action != .upscale {
                TextField(action == .relight ? "Lighting target (optional)" : "Target object and position", text: $target)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("nanoBananaTarget")
            }
            if action == .upscale {
                Picker("Resolution", selection: $upscaleResolution) {
                    ForEach(["2K", "4K", "8K"], id: \.self) { Text($0).tag($0) }
                }
            }
            if action.needsDetails {
                Text(action == .relight ? "Lighting and environment" : "Requested change").font(.headline)
                TextEditor(text: $details)
                    .frame(height: 90)
                    .padding(6)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 7))
                    .accessibilityIdentifier("nanoBananaDetails")
            }
            if action == .recolor {
                Text("Use a color name or HEX value, such as #C86D49.").font(.callout).foregroundStyle(.secondary)
            }
            if action == .replace {
                AIReferenceImagesView(images: $references)
            }
            Text(guidance).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if action != .upscale {
                DisclosureGroup("Review editing instruction") {
                    Text(action.prompt(target: target, details: details, hasSelection: hasSelection && !action.usesWholeCanvas))
                        .font(.caption).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
            if action != .upscale {
                Text(L10n.t("Runs in background. Manage requests from the AI task button above Layers."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("Cancel") { session.nanoBananaAction = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(session.isGeneratingAI ? "Working…" : "Apply") {
                    Task {
                        await session.runNanoBanana(action: action, target: target, details: details,
                                                    referencePNGs: references.map(\.png), upscaleResolution: upscaleResolution)
                    }
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .disabled(!canApply).accessibilityIdentifier("nanoBananaApply")
            }
        }
        .padding(24).frame(width: 560)
        .disabled(session.isGeneratingAI)
        .interactiveDismissDisabled(session.isGeneratingAI)
        .onChange(of: settings.selectedModel) { _, model in
            if !model.supportsNanoBananaEditing && !session.isGeneratingAI { session.nanoBananaAction = nil }
        }
    }

    private var guidance: String {
        if action == .decompose {
            return L10n.t("Creates a native folder containing an inpainted background and aligned transparent foreground layers. The entire decomposition can be undone in one step.")
        }
        if action == .upscale {
            return L10n.t("Resizes the document and existing layers together, then adds the higher-resolution result. Small 8K sources require an additional 4K request. Large outputs take longer and incur model charges.")
        }
        if action == .extract {
            return L10n.t("Extracts the named object as a transparent layer at its original position.")
        }
        if action == .select {
            return L10n.t("Describe one object clearly. The outline selects the original layer pixels. Drag inside it or use arrow keys to move the object; undo restores its position.")
        }
        if action == .relight {
            return L10n.t("Lighting updates the whole environment, including shadows and reflections. The result is added as a new layer.")
        }
        return hasSelection
            ? L10n.t("The selection creates a new repair layer with an editable feathered mask. Include the old object's shadow and reflection when removing or replacing it. The original layer stays intact.")
            : L10n.t("Describe the object precisely, or use Smart Object Selection first for a bounded edit. A full-scene result is added as a new layer.")
    }

}
