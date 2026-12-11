import AppKit
import Testing
@testable import Compositor

@MainActor
@Suite(.serialized)
struct LayerContextMenuTests {
    private func layer(_ name: String) throws -> ImageLayer {
        let context = try BrushRaster.context(width: 32, height: 32, mask: false)
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        return ImageLayer(asset: try AIImagePipeline.asset(from: #require(context.makeImage()), name: name), origin: .zero)
    }

    @Test func rightClickKeepsMultiSelectionAndMergesOnlyThoseLayers() throws {
        let session = EditorSession()
        let a = try layer("A"), b = try layer("B"), untouched = try layer("Untouched")
        session.document = CanvasDocument(width: 32, height: 32, layers: [a, b, untouched])
        session.selectLayers([a.id, b.id], primary: b.id)
        let coordinator = NativeLayerList.Coordinator(session: session)
        let table = LayerTableView(frame: NSRect(x: 0, y: 0, width: 260, height: 200))
        table.session = session; table.headerView = nil; table.rowHeight = 52
        table.allowsMultipleSelection = true
        let column = NSTableColumn(identifier: .init("layer")); column.width = 260
        table.addTableColumn(column)
        table.delegate = coordinator; table.dataSource = coordinator
        let window = NSWindow(contentRect: table.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = table
        coordinator.update(table)
        let row = try #require(session.layerRows.firstIndex { $0.layer.id == a.id })
        let point = table.convert(NSPoint(x: 180, y: table.rect(ofRow: row).midY), to: nil)
        let event = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        #expect(table.row(at: table.convert(event.locationInWindow, from: nil)) == row)
        let menu = try #require(table.menu(for: event))
        #expect(session.selectedLayerIDs == [a.id, b.id])
        let index = try #require(menu.items.firstIndex { $0.action == Selector(("mergeLayers")) })
        #expect(menu.items[index].title == L10n.t("Merge Selected Layers"))
        #expect(menu.items[index].isEnabled)
        menu.performActionForItem(at: index)
        #expect(session.document?.layers.count == 2)
        #expect(session.document?.layers.last == untouched)
        session.undo()
        #expect(session.document?.layers == [a, b, untouched])
        window.contentView = nil
    }

    @Test func mergingASelectedFolderAndChildDoesNotLeaveAnInvalidParent() throws {
        let session = EditorSession()
        var folder = ImageLayer(name: "Folder", blankSize: CGSize(width: 32, height: 32))
        folder.isGroup = true
        var a = try layer("A"), b = try layer("B")
        a.parentID = folder.id; b.parentID = folder.id
        session.document = CanvasDocument(width: 32, height: 32, layers: [folder, a, b])
        session.selectLayers([folder.id, a.id], primary: a.id)
        session.mergeLayers()
        #expect(session.document?.layers.count == 1)
        #expect(session.activeLayer?.parentID == nil)
        session.undo()
        #expect(session.document?.layers == [folder, a, b])
    }
}
