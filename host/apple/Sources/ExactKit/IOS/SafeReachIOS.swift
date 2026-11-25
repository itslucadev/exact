// A covered route's sides reached from UIKit's safe area, until content roots (LLP 1123 D3, D13 and D14 at stage 5)
// move reach and extension to the kernel's band. While the kernel covers a route, its band is unknown to it, so its
// reach and its `auto` extension are 0. This walk reads the route's cover and UIKit's views instead: the route's
// content scroller, where it starts at the route's top, runs under the side insets, its scroll view outset by main's
// own `setReach` and its content kept clear by UIKit's adjustment and the insets `reconcile` writes, as a hand-built
// screen's scroll view does under the iPhone Duo's side strip; and a box that mirrors its picture
// (`-exact-safe-area-extend`) mirrors to the screen's edge on the named sides it touches. The top and bottom are the
// route's clearance and bars (`ClearanceIOS.swift`, `PageEdgesIOS.swift`), and a list lays its own rows out across.
#if os(iOS) || os(tvOS)
import UIKit

/// PROTO (UIKit-first measurement): a box's route and the scroll settings owned by the reach pass
struct SafeReachState {
    /// PROTO (UIKit-first measurement): the route view whose top edge this box reaches or takes,
    /// available without walking ancestors during a frame operation
    weak var route: UIView?
    /// PROTO (UIKit-first measurement): the adjustment behavior set on the scroll view, undone when it stops reaching
    var behavior: UIScrollView.ContentInsetAdjustmentBehavior?
    /// PROTO (UIKit-first measurement): this pass's contribution to `contentInset` on axes UIKit does not adjust
    var inset: UIEdgeInsets = .zero
    /// PROTO (UIKit-first measurement): the scroll view given that inset; a replaced backing view starts from none
    var insetView: ObjectIdentifier?
    /// PROTO (UIKit-first measurement): the main-axis bounce set by this pass, undone when it no longer applies
    var bounce = false
    /// PROTO (UIKit-first measurement): the part of the reach crossing an enclosing scroller's padding, also inset by the composer
    var own: UIEdgeInsets = .zero
}

extension NodeView {
    /// The drawn border box in the superview, excluding the native safe-area reach.
    package var boxFrame: CGRect { frame.inset(by: reach) }
}

extension Presenter {
    /// Every shown route's reach, after a batch's frames.
    func reachSafeEdges() {
        for c in navigation.routeSurfaces.values where views[c.node.id] === c.node { reachSafeEdges(of: c) }
    }

    /// The reach again of each shown route holding one of `lists`, the grouped lists whose rows their sync carried into
    /// cells or put back (`GroupedListHost.sync`): that moves only their routes' views, so the others keep the reach the
    /// batch's walk gave them.
    func reachSafeEdges(holding lists: [NodeView]) {
        guard !lists.isEmpty else { return }
        for c in navigation.routeSurfaces.values where views[c.node.id] === c.node && lists.contains(where: { $0.isDescendant(of: c.node) }) {
            reachSafeEdges(of: c)
        }
    }

    private func reachSafeEdges(of c: any RouteSurface) {
        // A retained tab keeps its geometry and UIKit's offset while it is offscreen.
        guard let view = c.viewIfLoaded, view.window != nil else { return }
        // A route whose rows ride over its scroller as bars lays them out against the scroller's box (`PageEdgesIOS`):
        // its scroller keeps its box
        guard case .edges(let e)? = navigation.covers[c.node.id], c.ridingBars.isEmpty else {
            SafeReach.clear(c.node)
            return
        }
        let a = view.bounds
        let edge = e.top
        let s = CGRect(x: a.minX + e.left, y: a.minY + edge, width: max(0, a.width - e.left - e.right), height: max(0, a.height - edge - e.bottom))
        var walk = SafeReach(view: view, allocation: a, safe: s, pixel: 1 / max(1, view.traitCollection.displayScale)) {
            $0.safeReach.route = view
        }
        // The route's content scroller reaches the sides where it starts at the route's top: a scroller below rows
        // that ride over it as bars is placed by them (`PageEdgesIOS`), and keeps its box
        walk.content = navigation.automaticContentScroller(of: c).flatMap { node in
            abs(node.convert(node.laidOutBox, to: view).minY - s.minY) <= walk.pixel ? node : nil
        }
        // The route's node is laid out over the whole allocation and padded by its cover, so what it holds lies at
        // the safe edges: the walk starts at its children, on the side edges the cover pads. The top and bottom are
        // the bars' and the home indicator's, which the route's clearance and its bars already reach under
        // (`ClearanceIOS.swift`, `PageEdgesIOS.swift`)
        var padded: UIRectEdge = []
        if e.left > 0 { padded.insert(.left) }
        if e.right > 0 { padded.insert(.right) }
        for child in c.node.structuralChildren { _ = walk.visit(child, allowed: padded, edge: s) }
        walk.applyPlan()
    }

}

/// One route's walk: which edges each box touches, which it reaches, and the outset applied.
package struct SafeReach {
    let view: UIView, allocation: CGRect, safe: CGRect, pixel: CGFloat
    /// The route's content scroller (`navigationScroll`), the one scroller that reaches the sides, as UIKit's
    /// controller's content scroll view runs under them; a scroller inside a row keeps its box
    var content: NodeView?
    /// PROTO (UIKit-first measurement): the callback for each box that reaches or takes the top
    /// edge (`Presenter.reachMovingTops`)
    let reachesTop: (NodeView) -> Void
    /// Each box's outset as the walk decides it, a box after the boxes inside it (`applyPlan`).
    let plan = Plan()
    final class Plan { var steps: [(view: NodeView, take: UIEdgeInsets?, reach: UIEdgeInsets)] = [] }

    /// Applies the walk's outsets, each box before the boxes inside it. UIKit infers a view's safe area and margins
    /// from its superview's bounds when the view's own frame changes, and not when only the superview's bounds origin
    /// moves: outset before its superview, a view kept margins measured against the superview's old origin (an
    /// inset-grouped list in the iPhone Duo's inspector column lost its cards' 20-point inset when the Duo unfolded
    /// from a partial fold, until the list was built again). The walk reads boxes, which an outset does not move
    /// (`boxBounds`, less `take`), so it decides every outset before any is applied.
    func applyPlan() {
        for step in plan.steps.reversed() {
            if let take = step.take { Self.take(take, to: step.view) }
            Self.apply(step.reach, to: step.view)
        }
        plan.steps.removeAll()
    }

    /// The edges a box or something inside it reaches.
    @discardableResult
    func visit(_ v: NodeView, allowed: UIRectEdge, edge: CGRect? = nil) -> UIRectEdge {
        guard !v.isHidden else { plan.steps.append((v, nil, .zero)); return [] }
        let safe = edge ?? self.safe
        // Its laid-out box: its bounds less its reach (origin shifted) or less what it takes (origin kept).
        let r = v.convert(v.laidOutBox.inset(by: v.take), to: view)
        var touches: UIRectEdge = []
        if allowed.contains(.top), safe.minY > allocation.minY + pixel, abs(r.minY - safe.minY) <= pixel { touches.insert(.top) }
        if allowed.contains(.bottom), safe.maxY < allocation.maxY - pixel, abs(r.maxY - safe.maxY) <= pixel { touches.insert(.bottom) }
        if allowed.contains(.left), safe.minX > allocation.minX + pixel, abs(r.minX - safe.minX) <= pixel { touches.insert(.left) }
        if allowed.contains(.right), safe.maxX < allocation.maxX - pixel, abs(r.maxX - safe.maxX) <= pixel { touches.insert(.right) }
        // A box that mirrors its picture (`-exact-safe-area-extend`) does so as far as the allocation's edge on each
        // edge it names and touches, the safe area UIKit gives there, while the kernel has no band for it
        if let named = v.props["boxExtendEdges"]?.split(separator: " ").map({ $0 == "1" }), named.count == 4 {
            let out = UIEdgeInsets(top: named[0] && touches.contains(.top) ? r.minY - allocation.minY : 0,
                                   left: named[3] && touches.contains(.left) ? r.minX - allocation.minX : 0,
                                   bottom: named[2] && touches.contains(.bottom) ? allocation.maxY - r.maxY : 0,
                                   right: named[1] && touches.contains(.right) ? allocation.maxX - r.maxX : 0)
            if v.props["boxExtension"] == nil { v.setExtension(out) }
        }
        let decorated = Self.decorated(v)
        let contained = Self.contained(v)
        // What may reach inside it: where it touches, not past a clip that does not extend or a `contain`ed edge,
        // and in a scroller only across its scrolling axis (scrolled content never reaches along it).
        var inside = touches.subtracting(contained)
        // A clip stops what lies inside it only where it clips something: on an edge its laid-out content
        // overflows (a drawer at `left: -280px`), or on every edge for a shape that is not its box's rectangle.
        if Self.clips(v) { inside.subtract(decorated ? .all : Self.overflowing(v, in: view, box: r, pixel: pixel)) }
        if v.scroll != nil {
            let axes = Self.axes(v)
            if axes.y { inside.subtract([.top, .bottom]) }
            if axes.x { inside.subtract([.left, .right]) }
        }
        var below: UIRectEdge = []
        // Inside a scroller, the inner edge of its padding is a safe edge on each edge it touches: a carousel or a
        // row's fill that meets it reaches the allocation's edge, as UIKit's list lays an orthogonal section across
        // the whole collection view while its items start at the content-insets reference.
        var inner = safe
        if v.scroll != nil {
            let u = v.number("border_width")
            if inside.contains(.left) { inner.origin.x = r.minX + v.number("border_width_left", u) + v.number("padding_left"); inner.size.width = safe.maxX - inner.minX }
            if inside.contains(.right) { inner.size.width = r.maxX - v.number("border_width_right", u) - v.number("padding_right") - inner.minX }
        }
        for child in v.structuralChildren { below.formUnion(visit(child, allowed: inside, edge: inner)) }
        let leaf = v.container.subviews.allSatisfy { !($0 is NodeView) } && v.scroll == nil
        var leafTake: UIEdgeInsets?
        // A leaf that takes its edges (`-exact-safe-area-ignore`, §2.4) is laid out to the allocation's
        // edge with its content: its frame grows, its bounds origin stays, so what fills its bounds (a module's
        // view, its own layer) fills the band, and UIKit's safe area tells a native view where its controls go.
        if leaf {
            let taken = Self.ignored(v).intersection(touches)
            var take = UIEdgeInsets.zero
            if taken.contains(.top) { take.top = r.minY - allocation.minY }
            if taken.contains(.left) { take.left = r.minX - allocation.minX }
            if taken.contains(.bottom) { take.bottom = allocation.maxY - r.maxY }
            if taken.contains(.right) { take.right = allocation.maxX - r.maxX }
            leafTake = take
            // Its ancestors cover what it takes, so UIKit's safe area reaches the view inside it.
            below.formUnion(taken)
        }
        // Only a scroller reaches the sides, as a UIKit scroll view at the screen's edge does; a plain box that fills
        // to the side keeps its box (main's own box reach is the kernel's, at activation)
        // and so does a horizontal scroller in its content (a carousel), whose items scroll under the side and rest clear
        // of it at each end, as a hand-built screen's collection view nested in a vertical scroller does
        let surface = v.scroll != nil && (v === content || Self.carousel(v, in: content))
        var reach = UIEdgeInsets.zero
        // An edge a leaf takes is laid out to the allocation already: it does not also reach there.
        let takes = leaf ? Self.ignored(v) : []
        for edge in [UIRectEdge.top, .left, .bottom, .right] where touches.contains(edge) && !contained.contains(edge) && !takes.contains(edge) {
            // A list lays its own rows out across: it reaches the top and bottom bands, as a table runs under the home
            // indicator, and not the sides, where its cells would be moved under the strip
            if v.kind == "list", !Self.carousel(v, in: content), edge == .left || edge == .right { continue }
            // A decorated box covers for what reaches inside it but paints nothing new: the prototype
            // keeps it in its box (the design separates paint from coverage).
            // At an enclosing scroller's padding edge only a nested scroller reaches (UIKit's orthogonal section spans
            // the collection view); a fill stays inside the padding, as CSS paints it.
            let padded = (edge == .left && safe.minX > self.safe.minX + pixel) || (edge == .right && safe.maxX < self.safe.maxX - pixel)
            guard !decorated, (surface && (v.scroll != nil || !padded)) || below.contains(edge) else { continue }
            switch edge {
            case .top: reach.top = r.minY - allocation.minY
            case .left: reach.left = r.minX - allocation.minX
            case .bottom: reach.bottom = allocation.maxY - r.maxY
            default: reach.right = allocation.maxX - r.maxX
            }
        }
        // A box that ignores the band and that layout placed past the route's safe area into it (LLP 1123 D4) covers
        // that band already: its ancestors reach the edge too, so UIKit's safe area reaches the views inside it, as
        // for what a leaf takes
        let s = self.safe, ignores = Self.ignored(v).intersection(allowed)
        if ignores.contains(.top), s.minY > allocation.minY + pixel, r.minY < s.minY - pixel { below.insert(.top) }
        if ignores.contains(.bottom), s.maxY < allocation.maxY - pixel, r.maxY > s.maxY + pixel { below.insert(.bottom) }
        if ignores.contains(.left), s.minX > allocation.minX + pixel, r.minX < s.minX - pixel { below.insert(.left) }
        if ignores.contains(.right), s.maxX < allocation.maxX - pixel, r.maxX > s.maxX + pixel { below.insert(.right) }
        if reach.top > 0 || v.take.top > 0 { reachesTop(v) } // PROTO (UIKit-first measurement)
        // What of the reach lies inside the safe area: an enclosing scroller's padding, crossed to reach its edge.
        v.safeReach.own = UIEdgeInsets(top: 0, left: reach.left > 0 ? max(0, safe.minX - self.safe.minX) : 0,
                                  bottom: 0, right: reach.right > 0 ? max(0, self.safe.maxX - safe.maxX) : 0)
        plan.steps.append((v, leafTake, reach))
        var reached: UIRectEdge = below
        if reach.top > 0 { reached.insert(.top) }
        if reach.left > 0 { reached.insert(.left) }
        if reach.bottom > 0 { reached.insert(.bottom) }
        if reach.right > 0 { reached.insert(.right) }
        return reached
    }

    /// Outsets `v`'s frame by `reach` and shifts its bounds origin by as much. A reaching scroller's scroll view is
    /// framed to its outset bounds and UIKit adjusts its content on the axes it scrolls (`.scrollableAxes`). Every
    /// setting the pass owns is derived from the current state and undone when that state no longer asks for it, so a
    /// retained view ends as a cold mount would.
    /// Whether `v` is a horizontal scroller in the content of the route's content scroller.
    static func carousel(_ v: NodeView, in content: NodeView?) -> Bool {
        guard v.scroll != nil, let content, outer(v) === content else { return false }
        let a = axes(v)
        return a.x && !a.y
    }

    /// A carousel's side clearance (LLP 1123 C33): the content scroller around it takes the side band into its own
    /// inset, which UIKit takes out of the safe area of what it holds, so UIKit's adjustment gives the carousel none.
    /// Exact writes it under `.never` instead, the reach on each side, so its first item rests clear at its start and
    /// its last at its end while the items scroll under the band.
    static func applyCarousel(_ reach: UIEdgeInsets, to v: NodeView, _ sv: UIScrollView, scrollLeft: CGFloat) {
        let want = UIEdgeInsets(top: 0, left: reach.left, bottom: 0, right: reach.right)
        let old = v.safeReach.inset
        if reach == .zero {
            if v.safeReach.behavior == .never, sv.contentInsetAdjustmentBehavior == .never { sv.contentInsetAdjustmentBehavior = .automatic }
            v.safeReach.behavior = nil
        } else {
            if sv.contentInsetAdjustmentBehavior != .never { sv.contentInsetAdjustmentBehavior = .never }
            v.safeReach.behavior = .never
        }
        guard want != old else { return }
        sv.contentInset.left += want.left - old.left
        sv.contentInset.right += want.right - old.right
        v.safeReach.inset = want
        // The reach and UIKit's own adjustment each move the offset while the inset changes hands: CSS `scrollLeft` is
        // what it was before the reach, so the first item rests where layout put it
        if !sv.isTracking, !sv.isDragging, !sv.isDecelerating {
            sv.contentOffset.x = PixelGrid.offset(CGPoint(x: scrollLeft - sv.adjustedContentInset.left, y: sv.contentOffset.y), in: sv).x
        }
    }

    static func apply(_ reach: UIEdgeInsets, to v: NodeView) {
        // Leave a box the walk never reached alone: `setReach` marks reach given, which ends the platform's own
        // rules for it (a grouped list's side reach), and a scroller's insets and bounce are main's until it reaches
        let state = v.safeReach
        if reach == .zero, v.reach == .zero, state.behavior == nil, !state.bounce, state.inset == .zero { return }
        // The view is outset on the pixel grid by main's own reach (`setReach`): a scroller grows its scroll view, a
        // box its native view, each with its bounds origin shifted so its children stay where layout put them
        let scrollLeft = v.scroll.map { $0.contentOffset.x + $0.adjustedContentInset.left } ?? 0
        v.setReach(reach)
        guard let sv = v.scroll else { return }
        if outer(v) != nil, axes(v).x, !axes(v).y { applyCarousel(reach, to: v, sv, scrollLeft: scrollLeft); return }
        if reach == .zero {
            if let set = v.safeReach.behavior, sv.contentInsetAdjustmentBehavior == set { sv.contentInsetAdjustmentBehavior = .automatic } // PROTO: return UIKit's default
            v.safeReach.behavior = nil
        } else if v.presenter?.navigation.insetByUIKit(v) != true { // PROTO: leave navigation's adjustment alone
            // UIKit adjusts the axes it counts scrollable; bounce below makes those layout's axes
            let want: UIScrollView.ContentInsetAdjustmentBehavior = .scrollableAxes
            // `.always` is another owner's choice (a dialog sheet's scroller); the rest are this pass's or UIKit's default.
            if sv.contentInsetAdjustmentBehavior != want, sv.contentInsetAdjustmentBehavior != .always { sv.contentInsetAdjustmentBehavior = want }
            v.safeReach.behavior = sv.contentInsetAdjustmentBehavior == want ? want : nil // PROTO: own only the reach policy
        }
        v.fitScroll()
        // Each scroll axis that no enclosing scroller scrolls bounces, so UIKit's own test (`UIScrollView.h`: content
        // past the frame, or bounce) counts exactly the axes layout decided, whatever the native frame; on the other
        // axes the content is no wider than its laid-out port, so never past the outset frame. Only while it reaches.
        let axes = Self.axes(v), outer = Self.outer(v).map(Self.axes)
        // (`fitScroll` already bounces a vertical axis that no enclosing scroller scrolls vertically.)
        let bx = reach != .zero && axes.x && !(outer?.x ?? false)
        if bx != v.safeReach.bounce || (bx && !sv.alwaysBounceHorizontal) {
            if bx { sv.alwaysBounceHorizontal = true } else if v.safeReach.bounce { sv.alwaysBounceHorizontal = false }
            v.safeReach.bounce = bx
        }
        reconcile(v)
    }

    /// The content's place on each edge a scroller reaches: UIKit's adjustment on the axes UIKit adjusts, and
    /// `contentInset` for the part of the reach that is the safe area on the rest: the reach less what of it crosses
    /// an enclosing scroller's padding (`own`), which is the scroll view's safe-area inset at rest. Read from the
    /// reach, it changes in the pass that moves the reach. Read from the scroll view's safe area, it changed when
    /// UIKit gave a new one, against the old reach: a column opening moved a page by the whole old reach (280
    /// points on the iPhone Duo) until the batch that moved the reach. Which axes those are follows UIKit's
    /// rule (`UIScrollView.h`: `.scrollableAxes` adjusts an axis whose content passes the view's size or that
    /// bounces, `.always` every axis). PROTO: a primary `.automatic` scroller also adjusts vertically when its
    /// content fits. The adjusted inset trails a restoring bar; a safe-area change must not fill that lag.
    static func reconcile(_ v: NodeView) {
        // A carousel's side clearance is its own (`applyCarousel`)
        guard let sv = v.scroll, v.safeReach.behavior != .never else { return }
        if v.safeReach.insetView != ObjectIdentifier(sv) { v.safeReach.inset = .zero; v.safeReach.insetView = ObjectIdentifier(sv) }
        let r = v.reach, own = v.safeReach.own, ci = sv.contentInset
        let adjusts = (x: sv.contentSize.width > sv.bounds.width || sv.alwaysBounceHorizontal,
                       y: sv.contentSize.height > sv.bounds.height || sv.alwaysBounceVertical
                           || (sv.contentInsetAdjustmentBehavior == .automatic && v.presenter?.navigation.insetByUIKit(v) == true))
        func part(_ reach: CGFloat, _ own: CGFloat, _ adjusts: Bool) -> CGFloat {
            reach > 0 && !adjusts && sv.contentInsetAdjustmentBehavior != .always && sv.contentInsetAdjustmentBehavior != .never ? max(0, reach - own) : 0
        }
        let want = UIEdgeInsets(top: part(r.top, own.top, adjusts.y) + (r.top > 0 ? own.top : 0),
                                left: part(r.left, own.left, adjusts.x) + (r.left > 0 ? own.left : 0),
                                bottom: part(r.bottom, own.bottom, adjusts.y) + (r.bottom > 0 ? own.bottom : 0),
                                right: part(r.right, own.right, adjusts.x) + (r.right > 0 ? own.right : 0))
        let old = v.safeReach.inset
        guard want != old else { return }
        v.safeReach.inset = want
        // UIKit keeps the offset as an inset changes; content resting at its start stays there (CSS scrollLeft and
        // scrollTop 0), as it does when UIKit's own adjustment arrives.
        let atRest = !sv.isTracking && !sv.isDragging && !sv.isDecelerating // PROTO (UIKit-first measurement): leave a moving scroller's offset to UIKit
        let adj = sv.adjustedContentInset
        let atStart = (x: want.left != old.left && sv.contentOffset.x <= 0.5 - adj.left,
                       y: want.top != old.top && sv.contentOffset.y <= 0.5 - adj.top)
        sv.contentInset = UIEdgeInsets(top: ci.top + want.top - old.top, left: ci.left + want.left - old.left,
                                       bottom: ci.bottom + want.bottom - old.bottom, right: ci.right + want.right - old.right)
        guard atRest else { return }
        let now = sv.adjustedContentInset
        let o = CGPoint(x: atStart.x ? -now.left : sv.contentOffset.x, y: atStart.y ? -now.top : sv.contentOffset.y)
        if o != sv.contentOffset { sv.contentOffset = o } // PROTO: keep the resting edge UIKit reports, including its fractional inset
    }

    /// Whether `v` lies in another scroller's scrolled content (the presenter's viewport is no author's).
    static func nested(_ v: NodeView) -> Bool { outer(v) != nil }

    static func outer(_ v: NodeView) -> NodeView? {
        var up = v.superview
        while let u = up {
            if let scroll = u as? ScrollView, !(u is Viewport) { return scroll.scrollingNode }
            up = u.superview
        }
        return nil
    }

    static func outerMainAxis(_ v: NodeView) -> Axis? { outer(v).map(mainAxis) }

    enum Axis { case x, y }

    /// A scroller's main axis, from style: the one scrollable axis when the other is `hidden` or `clip`; with both
    /// scrollable, the inline axis for a row flex container that does not wrap or a column-flowing grid, else the
    /// block axis.
    static func mainAxis(_ v: NodeView) -> Axis {
        // A `scroll` or a `list` that says no vertical overflow scrolls vertically, as the kernel lays it out
        // (`NodeType::scrolls_by_default`)
        let byDefault = v.kind == "scroll" || v.kind == "list"
        let ox = v.style["overflow_x"]?.string ?? "visible", oy = v.style["overflow_y"]?.string ?? (byDefault ? "auto" : "visible")
        let sx = ox == "scroll" || ox == "auto", sy = oy == "scroll" || oy == "auto"
        if sx != sy { return sx ? .x : .y }
        let display = v.style["display"]?.string
        if display == "flex", !(v.style["flex_direction"]?.string ?? "row").hasPrefix("column"),
           (v.style["flex_wrap"]?.string ?? "nowrap") == "nowrap" { return .x }
        if display == "grid", (v.style["grid_auto_flow"]?.string ?? "row").hasPrefix("column") { return .x }
        return .y
    }

    /// The axes a scroller scrolls, from style and layout alone: its main axis, and an `auto` or `scroll` axis whose
    /// laid-out content overflows its laid-out port (CSS's scrollable overflow). Never the native frame, which reach
    /// outsets: reach does not feed back into what decides it.
    static func axes(_ v: NodeView) -> (x: Bool, y: Bool) {
        guard let sv = v.scroll else { return (false, false) }
        let main = mainAxis(v), port = v.laidOutBox.size
        // Content that passes the port by less than half a point is the port's rounding, not overflow
        let x = sv.scrollsX && (main == .x || sv.contentSize.width > port.width + 0.5)
        let y = sv.scrollsY && (main == .y || sv.contentSize.height > port.height + 0.5)
        return (x, y)
    }

    /// The edges where a clipping box's laid-out content overflows it, by more than a device pixel: what its clip
    /// clips. Nested scrollers and clips hold their own overflow, so only their boxes count.
    static func overflowing(_ v: NodeView, in view: UIView, box: CGRect, pixel: CGFloat) -> UIRectEdge {
        var out: UIRectEdge = []
        func walk(_ n: NodeView) {
            for c in n.structuralChildren where !c.isHidden {
                let r = c.convert(c.boxBounds.inset(by: c.take), to: view)
                if r.minY < box.minY - pixel { out.insert(.top) }
                if r.maxY > box.maxY + pixel { out.insert(.bottom) }
                if r.minX < box.minX - pixel { out.insert(.left) }
                if r.maxX > box.maxX + pixel { out.insert(.right) }
                if c.scroll == nil && !clips(c) { walk(c) }
            }
        }
        walk(v)
        return out
    }

    /// Outsets a leaf that takes its edges, its bounds origin kept.
    static func take(_ take: UIEdgeInsets, to v: NodeView) {
        guard take != v.take else { return }
        let base = v.frame.inset(by: v.take)
        v.take = take
        v.frame = base.inset(by: UIEdgeInsets(top: -take.top, left: -take.left, bottom: -take.bottom, right: -take.right))
    }

    /// The edges `-exact-safe-area-ignore` takes (`RouteGeometry.ignoredEdges`), `start` and `end` under the box's
    /// direction (right to left mirrors them).
    static func ignored(_ v: NodeView) -> UIRectEdge {
        RouteGeometry.ignoredEdges(v, rtl: v.effectiveUserInterfaceLayoutDirection == .rightToLeft)
    }

    static func clear(_ v: NodeView) {
        take(.zero, to: v)
        apply(.zero, to: v)
        for child in v.structuralChildren { clear(child) }
    }

    /// A plain fill: a colour or a material.
    static func fills(_ v: NodeView) -> Bool {
        if v.materialKind != nil { return true }
        guard let c = v.channels("background_color") else { return false }
        return c.count < 4 || c[3] > 0
    }

    package static func clips(_ v: NodeView) -> Bool {
        let x = v.style["overflow_x"]?.string ?? "visible", y = v.style["overflow_y"]?.string ?? "visible"
        return v.scroll == nil && (x != "visible" || y != "visible")
    }

    /// Paint that growing would change: a border, a corner radius, a shadow, an image, a clip path, a filter, a transform.
    static func decorated(_ v: NodeView) -> Bool {
        if v.number("border_width") > 0 { return true }
        for side in ["top", "right", "bottom", "left"] where v.number("border_width_" + side) > 0 { return true }
        if v.number("border_radius") > 0 { return true }
        for corner in ["top_left", "top_right", "bottom_left", "bottom_right"] where v.number("border_radius_" + corner) > 0 { return true }
        for key in ["box_shadow", "background_image", "clip_path", "filter", "transform"] {
            if let s = v.style[key]?.string, s != "none", !s.isEmpty { return true }
        }
        return false
    }

    /// No edge is contained: a box keeps off the edge by not touching it (a margin, its root's padding).
    static func contained(_ v: NodeView) -> UIRectEdge { [] }
}
#endif
