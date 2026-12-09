import AppKit
import GlimmerAI
import GlimmerCore

/// The agent's `transform_layer` step: Free Transform without the mouse, with the same rules
/// (text stays editable unless corners would rasterize it; layer masks follow the transform).
extension AIController {
    func performTransformLayer(_ step: AgentStep) throws {
        let s = session
        if let key = step.string("target")?.trimmingCharacters(in: .whitespaces), !key.isEmpty {
            guard let layer = s.state.allLayers.reversed().first(where: {
                $0.id.uuidString.caseInsensitiveCompare(key) == .orderedSame || $0.name.caseInsensitiveCompare(key) == .orderedSame
            }) else { throw StepError("No layer named “\(key)”.") }
            s.setActiveLayer(layer.id)
        }
        guard let layer = s.activeLayer else { throw StepError("There's no layer to transform.") }
        var corners: [SIMD2<Double>]?
        if case .array(let list)? = step.params["corners"] {
            let points = list.compactMap { v -> SIMD2<Double>? in
                guard case .array(let xy) = v, xy.count == 2, let x = xy[0].number, let y = xy[1].number else { return nil }
                return SIMD2(x, y)
            }
            guard points.count == 4, points.count == list.count else {
                throw StepError("corners needs four [x, y] points: top-left, top-right, bottom-right, bottom-left.", reason: "bad_corners")
            }
            // In the order given the outline must be convex and not cross itself.
            guard EditorSession.isConvex(points) else {
                throw StepError("These corners cross each other; give them top-left, top-right, bottom-right, bottom-left.", reason: "bad_corners")
            }
            corners = points
        }
        let errorBefore = s.errorMessage
        s.beginTransform()
        guard var t = s.transformSession else {
            // beginTransform explains in errorMessage (shown in the window); report it here instead.
            let message = s.errorMessage ?? "This layer can't be transformed."
            s.errorMessage = errorBefore
            throw StepError(message, reason: "cannot_transform")
        }
        if let corners {
            t.quad = corners
            t.mode = .distort
            s.transformSession = t
            s.updateTransformPreview()
        } else {
            // From the layer as it is now (issue #1): a smart object's box starts at its placement (scale and rotation
            // of its source), where the options bar shows percent of the source; the step's numbers are on top of that.
            let box = t.box
            s.setTransform(scaleXPercent: step.number("scaleX").map { $0 * box.scaleX },
                           scaleYPercent: step.number("scaleY").map { $0 * box.scaleY },
                           degrees: step.number("degrees").map { $0 + box.rotation * 180 / .pi })
            let move = SIMD2(step.number("moveX") ?? 0, step.number("moveY") ?? 0)
            if move != .zero, var t = s.transformSession {
                t.box.x += move.x
                t.box.y += move.y
                s.transformSession = t
                s.updateTransformPreview()
            }
            let skewX = (step.number("skewX") ?? 0) * .pi / 180, skewY = (step.number("skewY") ?? 0) * .pi / 180
            if skewX != 0 || skewY != 0, var t = s.transformSession {
                // Skew moves opposite edges apart, about the box's centre (still affine).
                let c = t.box.corners, centre = t.box.centre
                t.quad = c.map { p in SIMD2(p.x + tan(skewX) * (p.y - centre.y), p.y + tan(skewY) * (p.x - centre.x)) }
                t.mode = .skew
                s.transformSession = t
                s.updateTransformPreview()
            }
        }
        let rasterizing = s.textLayersToRasterize
        if rasterizing > 0, step.params["allowRasterize"]?.bool != true {
            s.cancelTransform()
            throw StepError("\(rasterizing) text layer\(rasterizing == 1 ? "" : "s") would become pixels; pass allowRasterize: true to allow it.",
                            reason: "would_rasterize_text")
        }
        let id = layer.id
        s.commitTransform(confirmed: true)
        if let after = s.state.layer(id: id) {   // as GET document gives them (AgentRouter.boundsInfo)
            let info = AgentRouter.boundsInfo(after, canvas: s.state.bounds)
            if !info.isEmpty { stepInfo = info }
        }
    }
}
