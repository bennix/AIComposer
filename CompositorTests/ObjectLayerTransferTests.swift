import AppKit
import Testing
@testable import Compositor

@MainActor
struct ObjectLayerTransferTests {
    private func image(color: CGColor, rect: CGRect) throws -> CGImage {
        let context = try BrushRaster.context(width: 64, height: 64, mask: false)
        context.setFillColor(color)
        context.fill(rect)
        return try #require(context.makeImage())
    }
    private func session() throws -> EditorSession {
        let session = EditorSession()
        let red = try image(color: CGColor(red: 1, green: 0, blue: 0, alpha: 1), rect: CGRect(x: 12, y: 16, width: 16, height: 24))
        session.insertGenerated(try AIImagePipeline.asset(from: red, name: "Source"))
        session.applySelection(CGPath(rect: CGRect(x: 12, y: 16, width: 16, height: 24), transform: nil),
                               mode: .replace, name: "Object", movesPixels: true)
        return session
    }
    private func pixels(_ session: EditorSession) async throws -> [UInt8] {
        let snapshot = try #require(session.projectSnapshot())
        let rendered = try await ImageExporter.shared.render(snapshot)
        return try AINanoBananaImages.pixels(rendered.image)
    }

    @Test func committedMovesOutsideEveryCanvasEdgeCanBeBroughtBackWhole() async throws {
        let session = try session()
        let before = try await pixels(session)
        let offsets: [CGSize] = [CGSize(width: -48, height: 0), CGSize(width: 80, height: 0),
                                 CGSize(width: 0, height: -48), CGSize(width: 0, height: 80),
                                 CGSize(width: -48, height: -48)]
        for offset in offsets {
            await session.nudgePixels(dx: offset.width, dy: offset.height)
            #expect(session.brushError == nil)
            #expect(session.selection?.movesPixels == true)
            await session.nudgePixels(dx: -offset.width, dy: -offset.height)
            #expect(session.brushError == nil)
            #expect(try await pixels(session) == before)
        }
    }

    @Test func previewCanCrossCanvasBoundsAndReturnWithoutLosingPixels() async throws {
        let session = try session()
        let before = try await pixels(session)
        #expect(session.beginPixelMove())
        session.movePixels(by: CGSize(width: -48, height: -48))
        session.movePixels(by: CGSize(width: 80, height: 80))
        session.movePixels(by: CGSize(width: 3, height: 0))
        await session.finishPixelMove()
        await session.nudgePixels(dx: -3, dy: 0)
        #expect(try await pixels(session) == before)
    }

    @Test func offCanvasObjectCanMoveToNewLayerAndReturnWholeWithOneStepUndo() async throws {
        let session = try session()
        let original = try await pixels(session)
        await session.nudgePixels(dx: -48, dy: 0)
        let before = session.document
        let sourceID = session.activeLayerID
        let undoCount = session.history.undoCount
        await session.moveSelectedObject()
        #expect(session.brushError == nil)
        #expect(!session.isTransferringObject)
        #expect(session.canMoveSelectedObjectToLayer)
        #expect(session.document?.layers.count == 2)
        #expect(session.activeLayerID != sourceID)
        #expect(session.selection?.path.boundingBoxOfPath.minX == -36)
        #expect(session.history.undoCount == undoCount + 1)
        session.undo()
        #expect(session.document == before)
        session.redo()
        await session.nudgePixels(dx: 48, dy: 0)
        #expect(try await pixels(session) == original)
    }

    @Test func existingAndBlankDestinationsKeepPositionsAndUndoBothLayersTogether() async throws {
        for blank in [false, true] {
            let session = try session()
            let sourceID = try #require(session.activeLayerID)
            if blank {
                session.addBlankLayer()
            } else {
                let blue = try image(color: CGColor(red: 0, green: 0, blue: 1, alpha: 1), rect: CGRect(x: 44, y: 44, width: 8, height: 8))
                session.insertGenerated(try AIImagePipeline.asset(from: blue, name: "Destination"))
            }
            let destinationID = try #require(session.activeLayerID)
            session.selectLayer(sourceID)
            let before = session.document
            let composite = try await pixels(session)
            let selection = session.selection
            let count = session.history.undoCount
            await session.moveSelectedObject(to: destinationID)
            #expect(session.brushError == nil)
            #expect(session.activeLayerID == destinationID)
            #expect(session.selection == selection)
            #expect(session.document?.layers.count == 2)
            #expect(try await pixels(session) == composite)
            #expect(session.history.undoCount == count + 1)
            session.undo()
            #expect(session.document == before)
            session.redo()
            #expect(try await pixels(session) == composite)
        }
    }

    @Test func invalidDestinationLeavesTheSourceIntact() async throws {
        let session = try session()
        let before = session.document
        await session.moveSelectedObject(to: UUID())
        #expect(session.document == before)
    }
}
