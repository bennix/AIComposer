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
    private var usesSelection: Bool { hasSelection && !action.usesWholeCanvas }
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
            if action.requiresPixelLayer {
                Label(L10n.format("Current layer: %@", session.activeLayer?.name ?? L10n.t("Untitled")), systemImage: "square.3.layers.3d")
                    .font(.callout.weight(.semibold)).foregroundStyle(Color.accentColor)
            }
            if usesSelection {
                VStack(alignment: .leading, spacing: 5) {
                    Label(L10n.t("Using current selection"), systemImage: "checkmark.circle.fill")
                        .font(.callout.weight(.semibold)).foregroundStyle(Color.accentColor)
                    Text(L10n.t(action.needsDetails
                        ? "The selection is the edit target. Describe your requested change below; no object position is required."
                        : "The selection is the edit target. No additional object position is required."))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityIdentifier("nanoBananaSelectionScope")
            }
            if !action.requiresPixelLayer && action != .upscale {
                TextField(L10n.t(action == .relight ? "Lighting target (optional)"
                    : usesSelection ? "Target description (optional; current selection is used)"
                    : "Target object and position"), text: $target)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("nanoBananaTarget")
            }
            if action == .upscale {
                Picker("Resolution", selection: $upscaleResolution) {
                    ForEach(["2K", "4K", "8K"], id: \.self) { Text($0).tag($0) }
                }
            }
            if action.needsDetails || action.requiresPixelLayer {
                Text(L10n.t(action == .fillHoles ? "Fill instructions (optional)" : action == .decompose ? "Semantic split instructions (optional)" : action == .relight ? "Lighting and environment" : "Requested change")).font(.headline)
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
                DisclosureGroup(L10n.t("Review editing instruction")) {
                    Text(action.prompt(target: target, details: details, hasSelection: hasSelection && !action.usesWholeCanvas))
                        .font(.caption).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
            if action != .upscale {
                Text(L10n.t("Runs in background. Manage requests from the AI task button above Layers."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button(L10n.t("Cancel")) { session.nanoBananaAction = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(L10n.t(session.isGeneratingAI ? "Working…" : usesSelection ? "Apply to Selection" : "Apply")) {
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
        if action == .fillHoles {
            return L10n.t("Fills enclosed transparent holes in the current layer only. Exterior transparency is preserved. The result is added as a masked repair layer; the original stays intact. No model request is sent if there are no holes.")
        }
        if action == .decompose {
            return L10n.t("Identifies meaningful objects, regions, text or requested parts in the current layer. Each named layer keeps the original pixels and position; unassigned pixels are preserved separately. Optional example: separate car body, wheels, windows and lights. The original is kept for comparison; undo restores it.")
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
