import XCTest
@testable import ZLPhotoBrowser

final class ZLPhotoBrowserTests: XCTestCase {
    func testSingleSampleRendersAsDot() {
        let path = makePath(start: CGPoint(x: 20, y: 20))
        let image = render(path: path, size: CGSize(width: 40, height: 40))

        XCTAssertGreaterThan(alpha(in: image, at: CGPoint(x: 20, y: 20)), 0)
    }

    func testSingleSampleCanBeHitByEraser() {
        let path = makePath(start: CGPoint(x: 20, y: 20))

        XCTAssertTrue(path.hitTest(CGPoint(x: 20, y: 20), extraRadius: 4))
    }

    func testDenseSamplesAreRetainedAndReachTrueEndpoint() throws {
        let path = makePath(start: CGPoint(x: 10, y: 10))
        let samples = [
            CGPoint(x: 10.02, y: 10.01),
            CGPoint(x: 10.04, y: 10.02),
            CGPoint(x: 10.08, y: 10.04),
            CGPoint(x: 10.16, y: 10.08),
        ]
        samples.forEach { path.addLine(to: $0) }
        let endpoint = try XCTUnwrap(samples.last)

        XCTAssertEqual(path.sampledPointCount, samples.count + 1)
        XCTAssertEqual(path.path.currentPoint.x, endpoint.x, accuracy: 0.0001)
        XCTAssertEqual(path.path.currentPoint.y, endpoint.y, accuracy: 0.0001)
    }

    func testTileSnapshotKeepsCrossBoundaryStrokeAndInvalidatesLocally() throws {
        let canvas = ZLDrawCanvasView(frame: CGRect(x: 0, y: 0, width: 600, height: 600))
        canvas.layoutIfNeeded()
        canvas.rebuild(paths: [], size: CGSize(width: 600, height: 600))

        let path = makePath(start: CGPoint(x: 252, y: 128))
        path.addLine(to: CGPoint(x: 260, y: 128))
        path.finishDrawing()
        canvas.commit(path, allPaths: [path])

        let committed = try XCTUnwrap(canvas.imageSnapshot())
        XCTAssertGreaterThan(alpha(in: committed, at: CGPoint(x: 256, y: 128)), 0)

        canvas.invalidate(paths: [path], using: [])
        let invalidated = try XCTUnwrap(canvas.imageSnapshot())
        XCTAssertEqual(alpha(in: invalidated, at: CGPoint(x: 256, y: 128)), 0)
    }

    func testDrawStrokeSessionPreservesEveryActualPointAndSeparatesPredictions() {
        let start = CGPoint(x: 10, y: 10)
        let actual = [CGPoint(x: 10.2, y: 10.1), CGPoint(x: 11, y: 10.5)]
        let predicted = [CGPoint(x: 12, y: 11)]
        let session = ZLDrawStrokeSession(actualPoints: [start])

        XCTAssertEqual(Array(session.takeUnrenderedActualPoints()), [start])
        session.append(actualPoints: actual, predictedPoints: predicted)

        XCTAssertEqual(Array(session.takeUnrenderedActualPoints()), actual)
        XCTAssertEqual(session.predictedPoints, predicted)
        session.clearPredictedPoints()
        XCTAssertTrue(session.predictedPoints.isEmpty)
    }

    func testCommittingStrokesDoesNotResampleExistingInkOrSplitTileSeams() throws {
        let size = CGSize(width: 600, height: 800)
        let canvas = ZLDrawCanvasView(frame: CGRect(origin: .zero, size: size))
        canvas.rebuild(paths: [], size: size)
        // Fractional brush widths are normal after converting from view to image
        // coordinates. The horizontal stroke crosses the x = 256 tile seam.
        func stroke(_ start: CGPoint, _ end: CGPoint) -> ZLDrawPath {
            let path = ZLDrawPath(pathColor: .red, pathWidth: 6.123,
                                  defaultLinePath: 2.345, ratio: 1, startPoint: start)
            path.addLine(to: end)
            path.finishDrawing()
            return path
        }
        var paths = [stroke(CGPoint(x: 100, y: 100), CGPoint(x: 110, y: 110))]
        canvas.commit(paths[0], allPaths: paths)
        paths.append(stroke(CGPoint(x: 230, y: 128), CGPoint(x: 280, y: 128)))
        canvas.commit(paths[1], allPaths: paths)
        let region = CGRect(x: 80, y: 80, width: 220, height: 80)
        let before = try pixels(in: XCTUnwrap(canvas.imageSnapshot()), rect: region)

        for _ in 0..<100 {
            let path = stroke(CGPoint(x: 200, y: 200), CGPoint(x: 205, y: 205))
            paths.append(path)
            canvas.commit(path, allPaths: paths)
        }
        let after = try pixels(in: XCTUnwrap(canvas.imageSnapshot()), rect: region)
        XCTAssertEqual(before, after, "New strokes must not move or blur previously committed ink")

        canvas.rebuild(paths: paths, size: size)
        let rebuilt = try pixels(in: XCTUnwrap(canvas.imageSnapshot()), rect: region)
        XCTAssertEqual(before, rebuilt, "Incremental and vector-based rendering must agree at tile seams")
    }

    func testRebuildUpdatesEdgeTilesWhenSizeChangesWithinTheSameGrid() throws {
        let canvas = ZLDrawCanvasView(frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        canvas.rebuild(paths: [], size: CGSize(width: 600, height: 800))
        let path = makePath(start: CGPoint(x: 625, y: 825))
        path.addLine(to: CGPoint(x: 640, y: 840))
        path.finishDrawing()
        // Both sizes use a 3 x 4 tile grid, but the last row/column must grow.
        canvas.rebuild(paths: [path], size: CGSize(width: 650, height: 850))
        let image = try XCTUnwrap(canvas.imageSnapshot())
        XCTAssertGreaterThan(alpha(in: image, at: CGPoint(x: 635, y: 835)), 0)
        let containers = canvas.subviews
        XCTAssertEqual(try XCTUnwrap(containers.map { $0.frame.maxX }.max()), 300, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(containers.map { $0.frame.maxY }.max()), 850 * 300 / 650, accuracy: 0.001)
    }

    func testDrawStrokeSessionReplaysAShortStrokeIntoItsPath() {
        let start = CGPoint(x: 10, y: 10)
        let end = CGPoint(x: 14, y: 13)
        let session = ZLDrawStrokeSession(actualPoints: [start])
        let path = makePath(start: start)
        _ = session.takeUnrenderedActualPoints()
        session.append(actualPoints: [CGPoint(x: 12, y: 11), end], predictedPoints: [])
        path.addLines(session.takeUnrenderedActualPoints())

        XCTAssertEqual(path.sampledPointCount, 3)
        XCTAssertEqual(path.path.currentPoint, end)
    }

    func testDrawStrokeSessionHasNoPendingPointsForAnEmptyBatch() {
        let session = ZLDrawStrokeSession(actualPoints: [])

        XCTAssertTrue(session.takeUnrenderedActualPoints().isEmpty)
    }

    func testEraserTouchEligibilityRejectsTheButtonExpandedHitArea() {
        let eraserButton = ZLEnlargeButton(frame: CGRect(x: 0, y: 0, width: 36, height: 36))
        eraserButton.enlargeInset = 30

        XCTAssertTrue(
            ZLEditImageViewController.isPointInsideDrawControl(
                CGPoint(x: -10, y: 18),
                control: eraserButton
            )
        )
    }

    func testDrawTouchEligibilityRejectsColorCollectionViewArea() {
        let colorCollectionView = UIView(frame: CGRect(x: 0, y: 0, width: 240, height: 50))

        XCTAssertTrue(
            ZLEditImageViewController.isPointInsideDrawControl(
                CGPoint(x: 120, y: 25),
                control: colorCollectionView
            )
        )
    }

    func testDrawTouchEligibilityRejectsEditToolCollectionViewArea() {
        let rootView = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
        let editToolCollectionView = UIView(frame: CGRect(x: 20, y: 490, width: 240, height: 30))
        rootView.addSubview(editToolCollectionView)

        XCTAssertTrue(
            ZLEditImageViewController.isPointInsideAnyDrawControl(
                CGPoint(x: 40, y: 505),
                in: rootView,
                controls: [editToolCollectionView]
            )
        )
    }

    func testDrawGestureIsAvailableAfterZoomEnds() {
        XCTAssertFalse(
            ZLEditImageViewController.shouldBlockDrawing(
                scrollPanState: .possible,
                pinchState: .ended,
                isDecelerating: false
            )
        )
    }

    func testSingleFingerDrawingHasPriorityOverScrollPanAfterZoom() {
        XCTAssertFalse(
            ZLEditImageViewController.shouldBlockDrawing(
                scrollPanState: .changed,
                pinchState: .possible,
                isDecelerating: false
            )
        )
    }

    func testDrawGestureIsBlockedWhilePinching() {
        XCTAssertTrue(
            ZLEditImageViewController.shouldBlockDrawing(
                scrollPanState: .possible,
                pinchState: .changed,
                isDecelerating: false,
            )
        )
    }

    func testDrawTouchCollectorOnlyFinishesWhenTheTrackedTouchEnds() {
        XCTAssertFalse(
            ZLDrawTouchCollector.shouldFinishTracking(
                hasCollectedTouch: true,
                collectedTouchIsEnding: false
            )
        )
        XCTAssertTrue(
            ZLDrawTouchCollector.shouldFinishTracking(
                hasCollectedTouch: true,
                collectedTouchIsEnding: true
            )
        )
    }

    func testDrawTouchCollectorCancelsTrackingWhenAnotherTouchBegins() {
        XCTAssertEqual(
            ZLDrawTouchCollector.beginAction(
                hasCollectedTouch: true,
                activeTouchCount: 2
            ),
            .cancelTracking
        )
    }

    func testDrawTouchCollectorRejectsMultiTouchWhenNoTouchIsTracked() {
        XCTAssertEqual(
            ZLDrawTouchCollector.beginAction(
                hasCollectedTouch: false,
                activeTouchCount: 2
            ),
            .reject
        )
    }

    func testDrawLineWidthDoesNotChangeWithImageZoomScale() {
        let configuredWidth: CGFloat = 6

        XCTAssertEqual(
            ZLEditImageViewController.effectiveDrawLineWidth(
                configuredWidth: configuredWidth,
                zoomScale: 1
            ),
            configuredWidth
        )
        XCTAssertEqual(
            ZLEditImageViewController.effectiveDrawLineWidth(
                configuredWidth: configuredWidth,
                zoomScale: 3
            ),
            configuredWidth
        )
    }

    func testCanvasPreviewShowsTheInitialDotBeforeAStrokeMoves() {
        let canvas = ZLDrawCanvasView(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
        canvas.layoutIfNeeded()
        canvas.rebuild(paths: [], size: CGSize(width: 40, height: 40))

        let path = makePath(start: CGPoint(x: 20, y: 20))
        canvas.showPreview(path)

        let image = UIGraphicsImageRenderer(size: canvas.bounds.size).image { context in
            canvas.layer.render(in: context.cgContext)
        }
        XCTAssertGreaterThan(alpha(in: image, at: CGPoint(x: 20, y: 20)), 0)
    }

    func testCanvasCanDiscardAnActivePreviewWithoutCommittingIt() {
        let canvas = ZLDrawCanvasView(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
        canvas.layoutIfNeeded()
        canvas.rebuild(paths: [], size: CGSize(width: 40, height: 40))

        canvas.showPreview(makePath(start: CGPoint(x: 20, y: 20)))
        canvas.clearPreview()

        let image = UIGraphicsImageRenderer(size: canvas.bounds.size).image { context in
            canvas.layer.render(in: context.cgContext)
        }
        XCTAssertEqual(alpha(in: image, at: CGPoint(x: 20, y: 20)), 0)
    }

    func testEditorTapGestureRejectsTopButtonsIncludingExpandedHitAreas() {
        let editor = makeEditor()
        let tap = LocatedTapGestureRecognizer()
        for button in [editor.cancelBtn, editor.undoBtn, editor.redoBtn] {
            tap.testLocation = editor.view.convert(
                CGPoint(x: -4, y: button.bounds.midY),
                from: button
            )
            XCTAssertFalse(editor.gestureRecognizerShouldBegin(tap))
        }
    }

    func testEditorDrawingPanRejectsToolbarButtons() throws {
        let editor = makeEditor()
        let collectionView = try XCTUnwrap(editor.bottomShadowView.subviews.compactMap { $0 as? UICollectionView }.first)
        let drawIndex = try XCTUnwrap(ZLPhotoConfiguration.default().editImageConfiguration.tools.firstIndex(of: .draw))
        editor.collectionView(collectionView, didSelectItemAt: IndexPath(item: drawIndex, section: 0))
        let pan = LocatedPanGestureRecognizer()
        for button in [editor.cancelBtn, editor.undoBtn, editor.redoBtn, editor.eraserBtn, editor.doneBtn] {
            pan.testLocation = editor.view.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), from: button)
            XCTAssertFalse(editor.gestureRecognizerShouldBegin(pan))
        }
        pan.testLocation = CGPoint(x: 160, y: 320)
        XCTAssertTrue(editor.gestureRecognizerShouldBegin(pan))
    }

    func testDrawingCollectorAndRootGesturesRejectButtonTouchesAtTouchDown() throws {
        let editor = makeEditor()
        let collectionView = try XCTUnwrap(editor.bottomShadowView.subviews.compactMap { $0 as? UICollectionView }.first)
        let drawIndex = try XCTUnwrap(ZLPhotoConfiguration.default().editImageConfiguration.tools.firstIndex(of: .draw))
        editor.collectionView(collectionView, didSelectItemAt: IndexPath(item: drawIndex, section: 0))
        editor.mainScrollView.zoomScale = 2
        let gestures = try XCTUnwrap(editor.view.gestureRecognizers)
        let collector = try XCTUnwrap(gestures.compactMap { $0 as? ZLDrawTouchCollector }.first)
        XCTAssertTrue(collector.delegate === editor)
        let touch = LocatedTouch(referenceView: editor.view)

        for button in [editor.cancelBtn, editor.undoBtn, editor.redoBtn, editor.eraserBtn, editor.doneBtn] {
            touch.testLocation = editor.view.convert(
                CGPoint(x: button.bounds.midX, y: button.bounds.midY), from: button
            )
            for gesture in gestures {
                XCTAssertFalse(editor.gestureRecognizer(gesture, shouldReceive: touch))
            }
            XCTAssertFalse(collector.shouldCollect?(touch) ?? true)
        }
        touch.testLocation = CGPoint(x: 160, y: 320)
        XCTAssertTrue(collector.shouldCollect?(touch) ?? false)
    }

    func testDrawControlEligibilityIncludesExpandedHitArea() {
        let root = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
        let button = ZLEnlargeButton(frame: CGRect(x: 260, y: 40, width: 30, height: 30))
        button.enlargeInset = 8
        root.addSubview(button)

        XCTAssertTrue(ZLEditImageViewController.isPointInsideAnyDrawControl(
            CGPoint(x: 256, y: 55), in: root, controls: [button]
        ))
    }

    func testDrawControlEligibilityIgnoresHiddenToolbar() {
        let root = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
        let toolbar = UIView(frame: root.bounds)
        let button = ZLEnlargeButton(frame: CGRect(x: 260, y: 40, width: 30, height: 30))
        root.addSubview(toolbar)
        toolbar.addSubview(button)
        toolbar.alpha = 0

        XCTAssertFalse(ZLEditImageViewController.isPointInsideAnyDrawControl(
            CGPoint(x: 275, y: 55), in: root, controls: [button]
        ))
    }

    func testToolbarRoutesExpandedButtonHitAreaToButton() {
        let toolbar = ZLPassThroughView(frame: CGRect(x: 0, y: 0, width: 320, height: 150))
        let button = ZLEnlargeButton(frame: CGRect(x: 260, y: 40, width: 30, height: 30))
        button.enlargeInset = 8
        toolbar.addSubview(button)
        let underlyingSticker = UIView(frame: toolbar.bounds)
        toolbar.findResponderSticker = { _ in underlyingSticker }

        XCTAssertTrue(toolbar.hitTest(CGPoint(x: 256, y: 55), with: nil) === button)
    }

    func testUndoRedoButtonsRestoreDrawingAndUpdateEnabledState() throws {
        let path = makePath(start: CGPoint(x: 20, y: 20))
        path.finishDrawing()
        let editor = makeEditor(editModel: ZLEditImageModel(drawPaths: [path], actions: [.draw(path)]))

        let canvas = try XCTUnwrap(editor.mainScrollView.subviews.flatMap { $0.subviews }.compactMap { $0 as? ZLDrawCanvasView }.first)
        let initialImage = try XCTUnwrap(canvas.imageSnapshot())
        XCTAssertGreaterThan(alpha(in: initialImage, at: CGPoint(x: 20, y: 20)), 0)
        XCTAssertTrue(editor.undoBtn.isEnabled)
        XCTAssertFalse(editor.redoBtn.isEnabled)
        let undoAction = try XCTUnwrap(editor.undoBtn.actions(forTarget: editor, forControlEvent: .touchUpInside)?.first)
        editor.perform(NSSelectorFromString(undoAction))
        XCTAssertFalse(editor.undoBtn.isEnabled)
        XCTAssertTrue(editor.redoBtn.isEnabled)
        let undoneImage = try XCTUnwrap(canvas.imageSnapshot())
        XCTAssertEqual(alpha(in: undoneImage, at: CGPoint(x: 20, y: 20)), 0)
        let redoAction = try XCTUnwrap(editor.redoBtn.actions(forTarget: editor, forControlEvent: .touchUpInside)?.first)
        editor.perform(NSSelectorFromString(redoAction))
        XCTAssertTrue(editor.undoBtn.isEnabled)
        XCTAssertFalse(editor.redoBtn.isEnabled)
        let redoneImage = try XCTUnwrap(canvas.imageSnapshot())
        XCTAssertGreaterThan(alpha(in: redoneImage, at: CGPoint(x: 20, y: 20)), 0)
    }

    func testSharedBrushSampleIsReadyBeforeLayoutAndUpdatesInBothModes() throws {
        let control = ZLBrushControlsView()
        control.isHidden = true
        let stack = try XCTUnwrap(control.subviews.compactMap { $0 as? UIStackView }.first)
        let mode = try XCTUnwrap(stack.arrangedSubviews.first as? UIStackView)
        let widthButton = try XCTUnwrap(mode.arrangedSubviews.first as? UIButton)
        let transparencyButton = try XCTUnwrap(mode.arrangedSubviews.last as? UIButton)
        let changeMode = try XCTUnwrap(transparencyButton.actions(forTarget: control, forControlEvent: .touchUpInside)?.first)
        let sample = try XCTUnwrap(stack.arrangedSubviews.last)
        let backdrop = try XCTUnwrap(sample.layer.sublayers?.last)
        let stroke = try XCTUnwrap(backdrop.sublayers?.last)

        control.update(width: 6, transparency: 0, strokeColor: .red)
        XCTAssertEqual(stroke.bounds.height, 6)
        XCTAssertEqual(stroke.backgroundColor, UIColor.red.cgColor)
        XCTAssertFalse(control.widthSlider.isHidden)
        XCTAssertTrue(control.transparencySlider.isHidden)
        XCTAssertTrue(widthButton.accessibilityTraits.contains(.selected))
        XCTAssertFalse(transparencyButton.accessibilityTraits.contains(.selected))
        XCTAssertNotNil(widthButton.image(for: .normal))
        XCTAssertNotNil(transparencyButton.image(for: .normal))
        XCTAssertEqual(widthButton.accessibilityLabel, localLanguageTextValue(.brushWidth))
        XCTAssertEqual(transparencyButton.accessibilityLabel, localLanguageTextValue(.brushTransparency))

        control.frame = CGRect(x: 0, y: 0, width: 280, height: ZLBrushControlsView.height)
        control.layoutIfNeeded()
        control.isHidden = false
        XCTAssertEqual(control.bounds.height, 44)
        XCTAssertEqual(mode.bounds.height, control.bounds.height)
        XCTAssertEqual(mode.layer.cornerRadius, control.layer.cornerRadius)
        XCTAssertEqual(widthButton.bounds.size, CGSize(width: 44, height: 44))
        XCTAssertEqual(transparencyButton.bounds.size, CGSize(width: 44, height: 44))
        XCTAssertTrue(sample.bounds.contains(backdrop.frame))

        control.update(width: 2, transparency: 0, strokeColor: .red)
        let swatchFrame = backdrop.frame
        XCTAssertEqual(stroke.bounds.height, 2)

        control.perform(NSSelectorFromString(changeMode), with: transparencyButton)
        XCTAssertTrue(control.widthSlider.isHidden)
        XCTAssertFalse(control.transparencySlider.isHidden)
        XCTAssertFalse(widthButton.accessibilityTraits.contains(.selected))
        XCTAssertTrue(transparencyButton.accessibilityTraits.contains(.selected))
        XCTAssertEqual(backdrop.frame, swatchFrame)

        let translucentRed = UIColor.red.withAlphaComponent(0.75)
        control.update(width: 2, transparency: 0.25, strokeColor: translucentRed)
        XCTAssertEqual(backdrop.frame, swatchFrame)
        XCTAssertEqual(stroke.backgroundColor, translucentRed.cgColor)

        control.perform(NSSelectorFromString(changeMode), with: widthButton)
        XCTAssertEqual(backdrop.frame, swatchFrame)
        XCTAssertEqual(stroke.backgroundColor, translucentRed.cgColor)
        XCTAssertEqual(control.widthSlider.value, 2)
        XCTAssertEqual(control.transparencySlider.value, 0.25)
        XCTAssertEqual(
            control.transparencySlider.accessibilityValue,
            NumberFormatter.localizedString(from: NSNumber(value: 0.25), number: .percent)
        )
        XCTAssertTrue(sample.bounds.contains(backdrop.frame))
    }

    func testBrushWidthSliderAppliesTheSelectedWidthAtStrokeStart() throws {
        let editor = makeEditor()
        let tools = try XCTUnwrap(editor.bottomShadowView.subviews.compactMap { $0 as? UICollectionView }.first)
        let drawIndex = try XCTUnwrap(ZLPhotoConfiguration.default().editImageConfiguration.tools.firstIndex(of: .draw))
        editor.collectionView(tools, didSelectItemAt: IndexPath(item: drawIndex, section: 0))

        let control = try XCTUnwrap(editor.view.subviews.compactMap { $0 as? ZLBrushControlsView }.first)
        let collector = try XCTUnwrap(editor.view.gestureRecognizers?.compactMap { $0 as? ZLDrawTouchCollector }.first)
        let canvas = try XCTUnwrap(editor.mainScrollView.subviews.flatMap { $0.subviews }.compactMap { $0 as? ZLDrawCanvasView }.first)
        let touch = LocatedTouch(referenceView: editor.view)

        XCTAssertEqual(control.widthSlider.value, 6)
        let changeWidth = try XCTUnwrap(control.widthSlider.actions(forTarget: editor, forControlEvent: .valueChanged)?.first)
        control.widthSlider.value = 2
        editor.perform(NSSelectorFromString(changeWidth), with: control.widthSlider)
        XCTAssertFalse(editor.undoBtn.isEnabled)

        touch.testLocation = CGPoint(x: 160, y: 200)
        collector.began?([touch], [])
        control.widthSlider.value = 20
        editor.perform(NSSelectorFromString(changeWidth), with: control.widthSlider)
        collector.ended?([touch], [])

        touch.testLocation = CGPoint(x: 160, y: 320)
        collector.began?([touch], [])
        collector.ended?([touch], [])
        XCTAssertEqual(editor.drawLineWidth, 20)

        let image = try XCTUnwrap(canvas.imageSnapshot())
        XCTAssertGreaterThan(alpha(in: image, at: CGPoint(x: 300, y: 375)), 0)
        XCTAssertEqual(alpha(in: image, at: CGPoint(x: 310, y: 375)), 0)
        XCTAssertGreaterThan(alpha(in: image, at: CGPoint(x: 310, y: 600)), 0)
    }

    func testBrushSlidersReserveTheirTouchAreasOnlyInBrushMode() throws {
        let editor = makeEditor()
        let tools = try XCTUnwrap(editor.bottomShadowView.subviews.compactMap { $0 as? UICollectionView }.first)
        let drawIndex = try XCTUnwrap(ZLPhotoConfiguration.default().editImageConfiguration.tools.firstIndex(of: .draw))
        let drawItem = IndexPath(item: drawIndex, section: 0)
        let control = try XCTUnwrap(editor.view.subviews.compactMap { $0 as? ZLBrushControlsView }.first)
        XCTAssertTrue(control.isHidden)

        editor.drawLineWidth = 12
        editor.collectionView(tools, didSelectItemAt: drawItem)
        editor.view.layoutIfNeeded()
        XCTAssertFalse(control.isHidden)
        XCTAssertEqual(control.widthSlider.value, 12)
        XCTAssertEqual(control.transparencySlider.value, 0)
        XCTAssertEqual(control.transparencySlider.maximumValue, 0.95)
        let touch = LocatedTouch(referenceView: editor.view)
        let gestures = try XCTUnwrap(editor.view.gestureRecognizers)
        let stack = try XCTUnwrap(control.subviews.compactMap { $0 as? UIStackView }.first)
        let mode = try XCTUnwrap(stack.arrangedSubviews.first as? UIStackView)
        let modeButtons = mode.arrangedSubviews.compactMap { $0 as? UIButton }
        XCTAssertEqual(modeButtons.count, 2)
        for (button, slider) in zip(modeButtons, [control.widthSlider, control.transparencySlider]) {
            let changeMode = try XCTUnwrap(button.actions(forTarget: control, forControlEvent: .touchUpInside)?.first)
            control.perform(NSSelectorFromString(changeMode), with: button)
            for interactiveView in [button, slider] {
                let center = CGPoint(x: interactiveView.bounds.midX, y: interactiveView.bounds.midY)
                touch.testLocation = editor.view.convert(center, from: interactiveView)
                let hitView = editor.view.hitTest(touch.testLocation, with: nil)
                XCTAssertTrue(hitView?.isDescendant(of: interactiveView) == true)
                for gesture in gestures {
                    XCTAssertFalse(editor.gestureRecognizer(gesture, shouldReceive: touch))
                }
            }
        }

        let toggleEraser = try XCTUnwrap(editor.eraserBtn.actions(forTarget: editor, forControlEvent: .touchUpInside)?.first)
        editor.perform(NSSelectorFromString(toggleEraser))
        XCTAssertTrue(control.isHidden)
        editor.perform(NSSelectorFromString(toggleEraser))
        XCTAssertFalse(control.isHidden)
        XCTAssertEqual(control.widthSlider.value, 12)

        editor.collectionView(tools, didSelectItemAt: drawItem)
        XCTAssertTrue(control.isHidden)
        for gesture in gestures {
            XCTAssertTrue(editor.gestureRecognizer(gesture, shouldReceive: touch))
        }
    }

    func testBrushTransparencyIsCapturedPerStrokeAndRestoredByRedo() throws {
        let editor = makeEditor()
        let tools = try XCTUnwrap(editor.bottomShadowView.subviews.compactMap { $0 as? UICollectionView }.first)
        let drawIndex = try XCTUnwrap(ZLPhotoConfiguration.default().editImageConfiguration.tools.firstIndex(of: .draw))
        editor.collectionView(tools, didSelectItemAt: IndexPath(item: drawIndex, section: 0))

        let control = try XCTUnwrap(editor.view.subviews.compactMap { $0 as? ZLBrushControlsView }.first)
        let collector = try XCTUnwrap(editor.view.gestureRecognizers?.compactMap { $0 as? ZLDrawTouchCollector }.first)
        let canvas = try XCTUnwrap(editor.mainScrollView.subviews.flatMap { $0.subviews }.compactMap { $0 as? ZLDrawCanvasView }.first)
        let changeTransparency = try XCTUnwrap(control.transparencySlider.actions(forTarget: editor, forControlEvent: .valueChanged)?.first)
        let touch = LocatedTouch(referenceView: editor.view)

        touch.testLocation = CGPoint(x: 160, y: 200)
        collector.began?([touch], [])
        control.transparencySlider.value = 0.25
        editor.perform(NSSelectorFromString(changeTransparency), with: control.transparencySlider)
        XCTAssertFalse(editor.undoBtn.isEnabled)
        collector.ended?([touch], [])

        touch.testLocation = CGPoint(x: 160, y: 320)
        collector.began?([touch], [])
        collector.ended?([touch], [])

        let first = CGPoint(x: 300, y: 375)
        let second = CGPoint(x: 300, y: 600)
        let snapshot = try XCTUnwrap(canvas.imageSnapshot())
        XCTAssertEqual(alpha(in: snapshot, at: first), 255)
        XCTAssertEqual(Double(alpha(in: snapshot, at: second)), 191.25, accuracy: 1)

        let undo = try XCTUnwrap(editor.undoBtn.actions(forTarget: editor, forControlEvent: .touchUpInside)?.first)
        let redo = try XCTUnwrap(editor.redoBtn.actions(forTarget: editor, forControlEvent: .touchUpInside)?.first)
        editor.perform(NSSelectorFromString(undo))
        XCTAssertEqual(alpha(in: try XCTUnwrap(canvas.imageSnapshot()), at: second), 0)
        editor.perform(NSSelectorFromString(redo))
        XCTAssertEqual(Double(alpha(in: try XCTUnwrap(canvas.imageSnapshot()), at: second)), 191.25, accuracy: 1)
    }

    func testTranslucentPreviewKeepsUniformOpacityWherePredictionJoins() {
        let size = CGSize(width: 72, height: 60)
        let canvas = ZLDrawCanvasView(frame: CGRect(origin: .zero, size: size))
        canvas.layoutIfNeeded()
        canvas.rebuild(paths: [], size: size)
        let path = ZLDrawPath(
            pathColor: .red.withAlphaComponent(0.5), pathWidth: 8, defaultLinePath: 0,
            ratio: 1, startPoint: CGPoint(x: 10, y: 30)
        )
        path.addLine(to: CGPoint(x: 35, y: 30))
        canvas.showPreview(path, predictedPath: path.predictedPath(adding: [CGPoint(x: 60, y: 30)]))

        let image = UIGraphicsImageRenderer(size: size).image { context in
            canvas.layer.render(in: context.cgContext)
        }
        for x in [20, 35, 50] {
            XCTAssertEqual(Double(alpha(in: image, at: CGPoint(x: x, y: 30))), 127.5, accuracy: 1)
        }
    }

    private func makeEditor(editModel: ZLEditImageModel? = nil) -> ZLEditImageViewController {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 320, height: 640), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 320, height: 640))
        }
        let editor = ZLEditImageViewController(image: image, editModel: editModel)
        editor.loadViewIfNeeded()
        editor.view.frame = CGRect(x: 0, y: 0, width: 320, height: 640)
        editor.view.setNeedsLayout()
        editor.view.layoutIfNeeded()
        return editor
    }

    static var allTests = [
        ("testSharedBrushSampleIsReadyBeforeLayoutAndUpdatesInBothModes", testSharedBrushSampleIsReadyBeforeLayoutAndUpdatesInBothModes),
        ("testBrushWidthSliderAppliesTheSelectedWidthAtStrokeStart", testBrushWidthSliderAppliesTheSelectedWidthAtStrokeStart),
        ("testBrushSlidersReserveTheirTouchAreasOnlyInBrushMode", testBrushSlidersReserveTheirTouchAreasOnlyInBrushMode),
        ("testBrushTransparencyIsCapturedPerStrokeAndRestoredByRedo", testBrushTransparencyIsCapturedPerStrokeAndRestoredByRedo),
        ("testTranslucentPreviewKeepsUniformOpacityWherePredictionJoins", testTranslucentPreviewKeepsUniformOpacityWherePredictionJoins),
        ("testCommittingStrokesDoesNotResampleExistingInkOrSplitTileSeams", testCommittingStrokesDoesNotResampleExistingInkOrSplitTileSeams),
        ("testRebuildUpdatesEdgeTilesWhenSizeChangesWithinTheSameGrid", testRebuildUpdatesEdgeTilesWhenSizeChangesWithinTheSameGrid),
        ("testDrawingCollectorAndRootGesturesRejectButtonTouchesAtTouchDown", testDrawingCollectorAndRootGesturesRejectButtonTouchesAtTouchDown),
        ("testEditorTapGestureRejectsTopButtonsIncludingExpandedHitAreas", testEditorTapGestureRejectsTopButtonsIncludingExpandedHitAreas),
        ("testEditorDrawingPanRejectsToolbarButtons", testEditorDrawingPanRejectsToolbarButtons),
        ("testDrawControlEligibilityIncludesExpandedHitArea", testDrawControlEligibilityIncludesExpandedHitArea),
        ("testDrawControlEligibilityIgnoresHiddenToolbar", testDrawControlEligibilityIgnoresHiddenToolbar),
        ("testToolbarRoutesExpandedButtonHitAreaToButton", testToolbarRoutesExpandedButtonHitAreaToButton),
        ("testUndoRedoButtonsRestoreDrawingAndUpdateEnabledState", testUndoRedoButtonsRestoreDrawingAndUpdateEnabledState),
        ("testSingleSampleRendersAsDot", testSingleSampleRendersAsDot),
        ("testSingleSampleCanBeHitByEraser", testSingleSampleCanBeHitByEraser),
        ("testDenseSamplesAreRetainedAndReachTrueEndpoint", testDenseSamplesAreRetainedAndReachTrueEndpoint),
        ("testTileSnapshotKeepsCrossBoundaryStrokeAndInvalidatesLocally", testTileSnapshotKeepsCrossBoundaryStrokeAndInvalidatesLocally),
        ("testDrawStrokeSessionPreservesEveryActualPointAndSeparatesPredictions", testDrawStrokeSessionPreservesEveryActualPointAndSeparatesPredictions),
        ("testDrawStrokeSessionReplaysAShortStrokeIntoItsPath", testDrawStrokeSessionReplaysAShortStrokeIntoItsPath),
        ("testDrawStrokeSessionHasNoPendingPointsForAnEmptyBatch", testDrawStrokeSessionHasNoPendingPointsForAnEmptyBatch),
        ("testEraserTouchEligibilityRejectsTheButtonExpandedHitArea", testEraserTouchEligibilityRejectsTheButtonExpandedHitArea),
        ("testDrawTouchEligibilityRejectsColorCollectionViewArea", testDrawTouchEligibilityRejectsColorCollectionViewArea),
        ("testDrawTouchEligibilityRejectsEditToolCollectionViewArea", testDrawTouchEligibilityRejectsEditToolCollectionViewArea),
        ("testDrawGestureIsAvailableAfterZoomEnds", testDrawGestureIsAvailableAfterZoomEnds),
        ("testSingleFingerDrawingHasPriorityOverScrollPanAfterZoom", testSingleFingerDrawingHasPriorityOverScrollPanAfterZoom),
        ("testDrawGestureIsBlockedWhilePinching", testDrawGestureIsBlockedWhilePinching),
        ("testDrawTouchCollectorOnlyFinishesWhenTheTrackedTouchEnds", testDrawTouchCollectorOnlyFinishesWhenTheTrackedTouchEnds),
        ("testDrawTouchCollectorCancelsTrackingWhenAnotherTouchBegins", testDrawTouchCollectorCancelsTrackingWhenAnotherTouchBegins),
        ("testDrawTouchCollectorRejectsMultiTouchWhenNoTouchIsTracked", testDrawTouchCollectorRejectsMultiTouchWhenNoTouchIsTracked),
        ("testDrawLineWidthDoesNotChangeWithImageZoomScale", testDrawLineWidthDoesNotChangeWithImageZoomScale),
        ("testCanvasPreviewShowsTheInitialDotBeforeAStrokeMoves", testCanvasPreviewShowsTheInitialDotBeforeAStrokeMoves),
        ("testCanvasCanDiscardAnActivePreviewWithoutCommittingIt", testCanvasCanDiscardAnActivePreviewWithoutCommittingIt),
    ]

    private func makePath(start: CGPoint) -> ZLDrawPath {
        ZLDrawPath(
            pathColor: .red,
            pathWidth: 8,
            defaultLinePath: 8,
            ratio: 1,
            startPoint: start
        )
    }

    private func pixels(in image: UIImage, rect: CGRect) throws -> Data {
        let pixelRect = rect.applying(CGAffineTransform(scaleX: image.scale, y: image.scale))
        let crop = try XCTUnwrap(image.cgImage?.cropping(to: pixelRect))
        var bytes = [UInt8](repeating: 0, count: crop.width * crop.height * 4)
        let context = try XCTUnwrap(CGContext(
            data: &bytes, width: crop.width, height: crop.height,
            bitsPerComponent: 8, bytesPerRow: crop.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
        return Data(bytes)
    }

    private func render(path: ZLDrawPath, size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            path.drawPath()
        }
    }

    private func alpha(in image: UIImage, at point: CGPoint) -> UInt8 {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let sampled = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(at: .zero)
        }
        guard let image = sampled.cgImage,
              let pixel = image.cropping(to: CGRect(x: point.x, y: point.y, width: 1, height: 1)) else {
            return 0
        }
        var bytes = [UInt8](repeating: 0, count: 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(
            data: &bytes,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        )
        context?.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return bytes[3]
    }
}

private final class LocatedTapGestureRecognizer: UITapGestureRecognizer {
    var testLocation: CGPoint = .zero

    override func location(in view: UIView?) -> CGPoint {
        testLocation
    }
}

private final class LocatedPanGestureRecognizer: UIPanGestureRecognizer {
    var testLocation: CGPoint = .zero

    override func location(in view: UIView?) -> CGPoint {
        testLocation
    }
}

private final class LocatedTouch: UITouch {
    private weak var referenceView: UIView?
    var testLocation: CGPoint = .zero

    init(referenceView: UIView) {
        self.referenceView = referenceView
        super.init()
    }

    override func location(in view: UIView?) -> CGPoint {
        guard let view else { return testLocation }
        return view.convert(testLocation, from: referenceView)
    }
}
