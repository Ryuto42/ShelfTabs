import AppKit

extension ShelfController {
    func mouseDown(at point: CGPoint) {
        // A missed mouseUp would otherwise keep the bar following a finished move.
        endLiveMove()
        dragTarget = nil
        dragSource = nil
        dragMoved = false
        missionControlRequested = false
        cancelTopHold()
        clearSnap()
        dividerDrag = nil
        if beginDividerDrag(at: point) { return }
        for info in WindowList.copy(onScreenOnly: true) where info.bounds.contains(point) {
            if info.pid == ownPID { return }
            if WindowList.isCandidate(info) {
                dragSource = info
                return
            }
        }
    }

    func mouseDragged(at point: CGPoint, flags: CGEventFlags, deltaY: CGFloat) {
        if dividerDrag != nil {
            let now = CACurrentMediaTime()
            guard now - lastDividerSync >= 1.0 / 60.0 else { return }
            lastDividerSync = now
            syncDivider()
            return
        }
        guard let source = dragSource else { return }
        followLiveMove(source.id)
        guard !missionControlRequested else { return }
        if dragMoved, updateMissionControlTrigger(at: point, deltaY: deltaY, source: source) { return }
        let now = CACurrentMediaTime()
        guard now - lastDragEvaluation >= 1.0 / 30.0 else { return }
        lastDragEvaluation = now
        updateDropTarget(at: point, flags: flags)
    }

    func flagsChanged(_ flags: CGEventFlags) {
        guard dragSource != nil, !missionControlRequested else { return }
        updateDropTarget(at: Geometry.axPoint(fromNS: NSEvent.mouseLocation), flags: flags)
    }

    func mouseUp(flags: CGEventFlags) {
        if dividerDrag != nil {
            // Let the native resize settle before the final sync.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [self] in finishDividerDrag() }
        }
        endLiveMove()
        let source = dragSource
        let target = dragTarget
        let snap = snapAction
        let snapVisible = snapVisible
        dragSource = nil
        dragTarget = nil
        dragMoved = false
        missionControlRequested = false
        cancelTopHold()
        highlight.hide()
        clearSnap()

        if let source, let snap {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [self] in
                snapDragged(source: source, action: snap, visible: snapVisible)
            }
        } else if let source, let target {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [self] in
                mergeDragged(source: source, target: target)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [self] in
            raiseBars()
        }
    }

    func handleShortcut(_ action: ShortcutAction) {
        switch action {
        case .previousTab: stepTab(by: -1)
        case .nextTab: stepTab(by: 1)
        case .layout(let layout): perform(layout)
        }
    }

    private func endLiveMove() {
        guard let id = liveMoveShelf else { return }
        liveMoveShelf = nil
        activeFrameChanged(id)
        placeBar(id)
    }

    private func stepTab(by delta: Int) {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ownPID,
              let focusedID = AXWindow.focusedWindowID(pid: app.processIdentifier),
              let windowID = memberID(for: focusedID),
              let next = store.step(from: windowID, by: delta) else { return }
        switchTo(next)
    }

    private func updateDropTarget(at point: CGPoint, flags: CGEventFlags) {
        guard let source = dragSource else { return }
        if !dragMoved, let bounds = WindowList.bounds(of: source.id), bounds.origin != source.bounds.origin {
            dragMoved = true
            restoreSizeIfUnsnapped(source, bounds: bounds, cursor: point)
        }
        if dragMoved, updateSnap(at: point, source: source) { return }

        guard dragMoved else {
            setDropTarget(nil)
            return
        }
        let pressed = flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])
        let modifier = pressed == AppSettings.mergeModifier.flag
        let excluded = Set(store.shelf(containing: source.id)?.windowIDs ?? [source.id])
        var target = WindowList.copy(onScreenOnly: true).first {
            WindowList.isCandidate($0) && $0.bounds.contains(point) && !excluded.contains($0.id)
        }
        if let candidate = target, !modifier, !Self.mergeZone(of: candidate.bounds).contains(point) {
            target = nil
        }
        setDropTarget(target)
    }

    private func setDropTarget(_ target: WindowInfo?) {
        guard target?.id != dragTarget?.id else { return }
        dragTarget = target
        if let target {
            highlight.show(axFrame: target.bounds)
        } else {
            highlight.hide()
        }
    }

    private static func mergeZone(of bounds: CGRect) -> CGRect {
        CGRect(x: bounds.minX, y: bounds.minY, width: min(110, bounds.width / 4), height: min(36, bounds.height / 6))
    }

    // MARK: - Mission Control

    private static let topHoldDuration: TimeInterval = 0.6
    private static let topPushDistance: CGFloat = 60

    // Only a hold or a firm push at the very top asks the host, so the top snap stays usable.
    private func updateMissionControlTrigger(at point: CGPoint, deltaY: CGFloat, source: WindowInfo) -> Bool {
        guard onRequestMissionControl != nil, Self.isAtTopEdge(point) else {
            cancelTopHold()
            return false
        }
        if deltaY < 0 { topPush -= deltaY }
        if topPush >= Self.topPushDistance {
            requestMissionControl(source)
            return true
        }
        if topHoldWork == nil {
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.dragSource?.id == source.id, !self.missionControlRequested else { return }
                self.requestMissionControl(source)
            }
            topHoldWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.topHoldDuration, execute: work)
        }
        return false
    }

    private func requestMissionControl(_ source: WindowInfo) {
        missionControlRequested = true
        cancelTopHold()
        clearSnap()
        setDropTarget(nil)
        onRequestMissionControl?(source.pid, source.id, source.bounds)
    }

    private func cancelTopHold() {
        topHoldWork?.cancel()
        topHoldWork = nil
        topPush = 0
    }

    private static func isAtTopEdge(_ point: CGPoint) -> Bool {
        let frames = NSScreen.screens.map { Geometry.axRect(fromNS: $0.frame) }
        guard let f = frames.first(where: { $0.insetBy(dx: 0, dy: -1).contains(point) }) else { return false }
        let above = CGPoint(x: point.x, y: f.minY - 1)
        return point.y <= f.minY + 2 && !frames.contains { $0 != f && $0.contains(above) }
    }

    // MARK: - Snap

    private func updateSnap(at point: CGPoint, source: WindowInfo) -> Bool {
        guard AppSettings.snapEnabled,
              let (area, screen) = Self.snapArea(at: point),
              let action = snapAction(for: area, at: point, screenFrame: Geometry.axRect(fromNS: screen.frame)),
              case let visible = ExternalDock.usableFrame(for: screen),
              let frame = WindowLayout.frame(for: action, current: source.bounds, visible: visible) else {
            clearSnap()
            return false
        }
        if area != .bottom { snapBottomEntry = nil }
        let appeared = snapAction == nil
        snapAction = action
        snapVisible = visible
        setDropTarget(nil)
        if frame != snapFrame {
            snapFrame = frame
            snapPreview.show(axFrame: frame)
        }
        if appeared, AppSettings.snapHaptics {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        return true
    }

    func clearSnap() {
        snapBottomEntry = nil
        guard snapAction != nil else { return }
        snapAction = nil
        snapFrame = nil
        snapPreview.hide()
    }

    private func snapAction(for area: SnapArea, at point: CGPoint, screenFrame: CGRect) -> LayoutAction? {
        let choice = AppSettings.snapChoice(for: area)
        if choice == SnapArea.thirds, area == .bottom {
            let third = min(2, max(0, Int((point.x - screenFrame.minX) / screenFrame.width * 3)))
            let entry = snapBottomEntry ?? third
            snapBottomEntry = entry
            switch (entry, third) {
            case (0, 1): return .firstTwoThirds
            case (2, 1): return .lastTwoThirds
            case (_, 0): return .firstThird
            case (_, 1): return .centerThird
            default: return .lastThird
            }
        }
        return LayoutAction(rawValue: choice).flatMap { $0.isSnappable ? $0 : nil }
    }

    private static func snapArea(at point: CGPoint) -> (SnapArea, NSScreen)? {
        let screens = NSScreen.screens
        let frames = screens.map { Geometry.axRect(fromNS: $0.frame) }
        guard let index = frames.firstIndex(where: { $0.contains(point) })
                ?? frames.firstIndex(where: { $0.insetBy(dx: -1, dy: -1).contains(point) }) else { return nil }
        let f = frames[index]
        let others = frames.enumerated().filter { $0.offset != index }.map(\.element)
        func adjacent(_ p: CGPoint) -> Bool { others.contains { $0.contains(p) } }

        let edge: CGFloat = 5
        let corner: CGFloat = 20
        let topEdge = notchTopEdge(of: screens[index], frame: f, x: point.x) ?? edge
        let left = point.x < f.minX + edge && !adjacent(CGPoint(x: f.minX - 1, y: point.y))
        let right = point.x >= f.maxX - edge && !adjacent(CGPoint(x: f.maxX + 1, y: point.y))
        let top = point.y < f.minY + topEdge && !adjacent(CGPoint(x: point.x, y: f.minY - 1))
        let bottom = point.y >= f.maxY - edge && !adjacent(CGPoint(x: point.x, y: f.maxY + 1))
        let nearLeft = point.x < f.minX + corner
        let nearRight = point.x >= f.maxX - corner
        let nearTop = point.y < f.minY + corner
        let nearBottom = point.y >= f.maxY - corner

        let area: SnapArea
        if (top && nearLeft) || (left && nearTop) {
            area = .topLeftCorner
        } else if (top && nearRight) || (right && nearTop) {
            area = .topRightCorner
        } else if (bottom && nearLeft) || (left && nearBottom) {
            area = .bottomLeftCorner
        } else if (bottom && nearRight) || (right && nearBottom) {
            area = .bottomRightCorner
        } else if top {
            area = .top
        } else if left {
            area = .left
        } else if right {
            area = .right
        } else if bottom {
            area = .bottom
        } else {
            return nil
        }
        return (area, screens[index])
    }

    // Under the notch the top snap reaches just past the menu bar, so it works without pushing into the edge.
    private static func notchTopEdge(of screen: NSScreen, frame f: CGRect, x: CGFloat) -> CGFloat? {
        guard screen.safeAreaInsets.top > 0,
              let leftArea = screen.auxiliaryTopLeftArea,
              let rightArea = screen.auxiliaryTopRightArea else { return nil }
        let margin: CGFloat = 120
        guard x >= f.minX + leftArea.width - margin, x <= f.maxX - rightArea.width + margin else { return nil }
        let menuBar = max(screen.safeAreaInsets.top, screen.frame.maxY - screen.visibleFrame.maxY)
        return menuBar + 10
    }

    private func restoreSizeIfUnsnapped(_ source: WindowInfo, bounds: CGRect, cursor: CGPoint) {
        guard AppSettings.snapRestoreSize,
              let record = snapRecords[source.id],
              Self.approximatelyEqual(source.bounds, record.snapped),
              let element = tracker.element(of: source.id) ?? AXWindow.element(pid: source.pid, id: source.id) else { return }
        snapRecords.removeValue(forKey: source.id)
        let size = record.restore.size
        guard size != bounds.size, bounds.width > 0 else { return }
        let relativeX = (cursor.x - bounds.minX) / bounds.width
        animator.cancel(source.id)
        EnhancedUI.withSuspended(for: element) {
            AXWindow.setSize(size, of: element)
            AXWindow.setPosition(CGPoint(x: (cursor.x - relativeX * size.width).rounded(), y: bounds.minY), of: element)
        }
    }

    private func snapDragged(source: WindowInfo, action: LayoutAction, visible: CGRect) {
        guard let element = tracker.element(of: source.id) ?? AXWindow.element(pid: source.pid, id: source.id),
              let current = AXWindow.frame(of: element),
              let frame = WindowLayout.frame(for: action, current: current, visible: visible) else { return }
        applyLayout(windowID: source.id, element: element, frame: frame) { [weak self] windowID, element in
            self?.offerSnapAssist(windowID: windowID, element: element, action: action, visible: visible)
        }
    }

    private func perform(_ action: LayoutAction) {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ownPID,
              let focusedID = AXWindow.focusedWindowID(pid: app.processIdentifier),
              let focusedElement = tracker.element(of: focusedID) ?? AXWindow.element(pid: app.processIdentifier, id: focusedID),
              !AXWindow.isFullScreen(focusedElement) else { return }
        let (windowID, element) = layoutTarget(windowID: focusedID, element: focusedElement)
        guard let current = AXWindow.frame(of: element) else { return }

        if action == .restore {
            guard let record = snapRecords.removeValue(forKey: windowID) else { return }
            applyLayout(windowID: windowID, element: element, frame: record.restore, recordSnap: false)
            return
        }
        guard let frame = action.targetFrame(current: current) else { return }
        applyLayout(windowID: windowID, element: element, frame: frame) { [weak self] windowID, element in
            guard let screen = Geometry.screen(containingAX: frame) else { return }
            self?.offerSnapAssist(windowID: windowID, element: element, action: action, visible: ExternalDock.usableFrame(for: screen))
        }
    }

    func place(pid: pid_t, windowID: CGWindowID, in rect: CGRect) {
        if let shelf = store.shelf(containing: windowID), shelf.activeWindowID != windowID {
            switchTo(windowID)
        }
        guard let element = tracker.element(of: windowID) ?? AXWindow.element(pid: pid, id: windowID) else { return }
        if AXWindow.isMinimized(element) {
            AXWindow.setMinimized(false, of: element)
        }
        applyLayout(windowID: windowID, element: element, frame: rect)
        AXWindow.focus(element, pid: pid)
    }

    // Puts a snapped window back to the frame it had before snapping. Returns that frame (CG coordinates), or nil if it was not snapped.
    func restoreSnapped(pid: pid_t, windowID: CGWindowID) -> CGRect? {
        guard let record = snapRecords[windowID],
              let element = tracker.element(of: windowID) ?? AXWindow.element(pid: pid, id: windowID) else { return nil }
        snapRecords.removeValue(forKey: windowID)
        applyLayout(windowID: windowID, element: element, frame: record.restore, recordSnap: false)
        return record.restore
    }

    // Asks the host to fill the space a half or third snap left open, unless a window already sits there.
    private func offerSnapAssist(windowID: CGWindowID, element: AXUIElement, action: LayoutAction, visible: CGRect) {
        guard let onSnapPlaced, !missionControlRequested,
              let placed = AXWindow.frame(of: element),
              let empty = WindowLayout.emptyRect(beside: placed, for: action, visible: visible) else { return }
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success else { return }
        let excluded = Set(store.shelf(containing: windowID)?.windowIDs ?? [windowID])
        let emptyArea = empty.width * empty.height
        let occupied = WindowList.copy(onScreenOnly: true).contains { info in
            guard WindowList.isCandidate(info), !excluded.contains(info.id) else { return false }
            let overlap = info.bounds.intersection(empty)
            guard !overlap.isNull else { return false }
            return overlap.width * overlap.height >= emptyArea * 0.9 && info.bounds.width * info.bounds.height <= emptyArea * 1.25
        }
        guard !occupied else { return }
        onSnapPlaced(empty, windowID, pid)
    }

    private func layoutTarget(windowID: CGWindowID, element: AXUIElement) -> (CGWindowID, AXUIElement) {
        if let shelf = store.shelf(containing: windowID), shelf.activeWindowID != windowID,
           let activeElement = tracker.element(of: shelf.activeWindowID) {
            return (shelf.activeWindowID, activeElement)
        }
        return (windowID, element)
    }

    private func applyLayout(
        windowID: CGWindowID,
        element: AXUIElement,
        frame: CGRect,
        recordSnap: Bool = true,
        completion: ((CGWindowID, AXUIElement) -> Void)? = nil
    ) {
        let (windowID, element) = layoutTarget(windowID: windowID, element: element)
        let current = AXWindow.frame(of: element)

        if recordSnap, let current {
            let restore = snapRecords[windowID].flatMap { Self.approximatelyEqual(current, $0.snapped) ? $0.restore : nil } ?? current
            snapRecords[windowID] = SnapRecord(restore: restore, snapped: frame)
            pruneSnapRecords()
        }

        let shelfID = store.shelf(containing: windowID)?.id
        let finish = { [weak self] in
            guard let self else { return }
            if let shelfID {
                self.activeFrameChanged(shelfID)
                self.placeBar(shelfID)
            }
            if let actual = AXWindow.frame(of: element), self.snapRecords[windowID] != nil, recordSnap {
                self.snapRecords[windowID]?.snapped = actual
            }
            completion?(windowID, element)
        }

        animator.cancel(windowID)
        if AppSettings.animateWindowMove, let current, current != frame {
            animator.animate(windowID, element: element, from: current, to: frame, completion: finish)
        } else {
            AXWindow.setFrame(frame, of: element)
            finish()
        }
    }

    func snappedWindowIDs() -> Set<CGWindowID> {
        let frames = WindowList.describe(Array(snapRecords.keys))
        return Set(frames.filter { info in snapRecords[info.id].map { Self.approximatelyEqual(info.bounds, $0.snapped) } ?? false }.map(\.id))
    }

    // MARK: - Divider between two snapped windows

    private func beginDividerDrag(at point: CGPoint) -> Bool {
        let windows = WindowList.copy(onScreenOnly: true).filter { WindowList.isCandidate($0) && $0.pid != ownPID }
        // The front window on each side of the cursor must be the pair; a window covering the edge blocks it.
        func front(at p: CGPoint) -> WindowInfo? { windows.first { $0.bounds.contains(p) } }
        let reach: CGFloat = 8
        for (dx, dy, stacked) in [(reach, CGFloat(0), false), (0, reach, true)] {
            guard let a = front(at: CGPoint(x: point.x - dx, y: point.y - dy)),
                  let b = front(at: CGPoint(x: point.x + dx, y: point.y + dy)),
                  a.id != b.id else { continue }
            let f = a.bounds, g = b.bounds
            // Snapped by us, or laid out edge to edge (split before a restart, or by hand) — both count as a split.
            let snapped = snapRecords[a.id] != nil && snapRecords[b.id] != nil
            let flush = stacked
                ? abs(f.minX - g.minX) <= 4 && abs(f.maxX - g.maxX) <= 4 && abs(f.maxY - g.minY) <= 4
                : abs(f.minY - g.minY) <= 4 && abs(f.maxY - g.maxY) <= 4 && abs(f.maxX - g.minX) <= 4
            guard snapped || flush else { continue }
            let aligned = stacked
                ? abs(f.minX - g.minX) < 16 && abs(f.maxX - g.maxX) < 16 && abs(f.maxY - g.minY) < 24 && abs(point.y - f.maxY) <= reach
                : abs(f.minY - g.minY) < 16 && abs(f.maxY - g.maxY) < 16 && abs(f.maxX - g.minX) < 24 && abs(point.x - f.maxX) <= reach
            guard aligned,
                  let ea = tracker.element(of: a.id) ?? AXWindow.element(pid: a.pid, id: a.id),
                  let eb = tracker.element(of: b.id) ?? AXWindow.element(pid: b.pid, id: b.id) else { continue }
            dividerDrag = DividerDrag(first: a, second: b, firstElement: ea, secondElement: eb, stacked: stacked)
            return true
        }
        return false
    }

    // Moves the window that was not grabbed so the two keep meeting at the dragged edge.
    private func syncDivider() {
        guard var d = dividerDrag,
              let fa = WindowList.bounds(of: d.first.id), let fb = WindowList.bounds(of: d.second.id) else { return }
        let a0 = d.first.bounds, b0 = d.second.bounds
        if d.firstGrabbed == nil {
            let aMoved = d.stacked ? abs(fa.maxY - a0.maxY) > 0.5 : abs(fa.maxX - a0.maxX) > 0.5
            let bMoved = d.stacked ? abs(fb.minY - b0.minY) > 0.5 : abs(fb.minX - b0.minX) > 0.5
            guard aMoved != bMoved else { return }
            d.firstGrabbed = aMoved
            dividerDrag = d
        }
        guard let firstGrabbed = d.firstGrabbed else { return }
        if firstGrabbed {
            let edge = d.stacked ? fa.maxY : fa.maxX
            let target = d.stacked
                ? CGRect(x: b0.minX, y: edge, width: b0.width, height: b0.maxY - edge)
                : CGRect(x: edge, y: b0.minY, width: b0.maxX - edge, height: b0.height)
            if target != fb { AXWindow.setFrame(target, of: d.secondElement) }
        } else {
            let edge = d.stacked ? fb.minY : fb.minX
            let target = d.stacked
                ? CGRect(x: a0.minX, y: a0.minY, width: a0.width, height: edge - a0.minY)
                : CGRect(x: a0.minX, y: a0.minY, width: edge - a0.minX, height: a0.height)
            if target != fa { AXWindow.setFrame(target, of: d.firstElement) }
        }
    }

    // After the drag, the follower may have stopped at its minimum size; pull the grabbed window back to meet it,
    // and remember the new frames as the snapped ones so both still count as one split.
    private func finishDividerDrag() {
        syncDivider()
        guard let d = dividerDrag else { return }
        dividerDrag = nil
        guard let grabbedFirst = d.firstGrabbed,
              let fa = AXWindow.frame(of: d.firstElement), let fb = AXWindow.frame(of: d.secondElement) else { return }
        let gap = d.stacked ? fb.minY - fa.maxY : fb.minX - fa.maxX
        if abs(gap) > 1 {
            if grabbedFirst {
                let fixed = d.stacked ? CGRect(x: fa.minX, y: fa.minY, width: fa.width, height: fb.minY - fa.minY)
                                      : CGRect(x: fa.minX, y: fa.minY, width: fb.minX - fa.minX, height: fa.height)
                AXWindow.setFrame(fixed, of: d.firstElement)
            } else {
                let fixed = d.stacked ? CGRect(x: fb.minX, y: fa.maxY, width: fb.width, height: fb.maxY - fa.maxY)
                                      : CGRect(x: fa.maxX, y: fb.minY, width: fb.maxX - fa.maxX, height: fb.height)
                AXWindow.setFrame(fixed, of: d.secondElement)
            }
        }
        if let a = AXWindow.frame(of: d.firstElement) { snapRecords[d.first.id]?.snapped = a }
        if let b = AXWindow.frame(of: d.secondElement) { snapRecords[d.second.id]?.snapped = b }
    }

    private func pruneSnapRecords() {
        guard snapRecords.count > 50 else { return }
        let alive = Set(WindowList.describe(Array(snapRecords.keys)).map(\.id))
        snapRecords = snapRecords.filter { alive.contains($0.key) }
    }
}
