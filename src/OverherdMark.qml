import QtQuick
import QtQuick.Shapes

// The Overherd mark (branding/herdscope): a round scope from above, its
// sweep passing over a small flock; the sweep has just caught one sheep, lit:
// the agent that needs you. Drawn here rather than from the SVG (whose
// currentColor Qt draws black), so it stays sharp at bar size and takes the
// theme's colours. Geometry is the logo's 64-unit grid (herdscope/icon.svg).
Item {
  id: root

  property real size: 64
  // The scope's rings and the flock.
  property color color: "white"
  // The sweep and the lit sheep.
  property color accentColor: root.color
  // Bar icons draw about 14-18 px wide: thicker rings, no legs.
  property real weight: 1.0
  property bool legs: true
  readonly property real unit: size / 64

  function faded(c, opacity) { return Qt.rgba(c.r, c.g, c.b, c.a * opacity) }

  // A circle as two arcs (same direction, so overlaps fill under WindingFill).
  function circle(cx, cy, r) {
    return "M" + (cx - r) + " " + cy + " A" + r + " " + r + " 0 1 0 " + (cx + r) + " " + cy
         + " A" + r + " " + r + " 0 1 0 " + (cx - r) + " " + cy + " Z "
  }
  // One sheep (about 16 x 11 units at k = 1, facing right) at x, y: four wool
  // puffs and a head tilted 20 degrees.
  function sheepBody(x, y, k) {
    function p(dx, dy) { return [x + dx * k, y + dy * k] }
    var d = ""
    ;[[-4, 0, 3], [0, -1.6, 3.3], [4, 0, 3], [0, 1.4, 3]].forEach(function(c) {
      var q = p(c[0], c[1]); d += circle(q[0], q[1], c[2] * k)
    })
    // The head: an ellipse rx 2, ry 2.6 at (7.8, -1.4), rotated 20 degrees;
    // its ends on the long-tilted x axis are (7.8 +- 2 cos 20, -1.4 +- 2 sin 20).
    var a = p(9.679, -0.716), b = p(5.921, -2.084)
    var rx = 2 * k, ry = 2.6 * k
    d += "M" + a[0] + " " + a[1] + " A" + rx + " " + ry + " 20 1 0 " + b[0] + " " + b[1]
       + " A" + rx + " " + ry + " 20 1 0 " + a[0] + " " + a[1] + " Z "
    return d
  }
  function sheepLegs(x, y, k) {
    return "M" + (x - 3 * k) + " " + (y + 3.6 * k) + " V" + (y + 7 * k)
         + " M" + (x + 3 * k) + " " + (y + 3.6 * k) + " V" + (y + 7 * k)
  }

  width: size
  height: size
  implicitWidth: size
  implicitHeight: size

  Shape {
    width: 64
    height: 64
    preferredRendererType: Shape.CurveRenderer
    transform: Scale { xScale: root.unit; yScale: root.unit }

    ShapePath { // the sweep's wake
      strokeColor: "transparent"
      fillColor: root.faded(root.accentColor, 0.28)
      PathSvg { path: "M32 32 L32 7.5 A24.5 24.5 0 0 1 53.63 20.5 Z" }
    }
    ShapePath { // the outer ring
      strokeColor: root.color
      strokeWidth: 4 * root.weight
      fillColor: "transparent"
      PathSvg { path: root.circle(32, 32, 27) }
    }
    ShapePath { // the inner ring
      strokeColor: root.faded(root.color, 0.55)
      strokeWidth: 2.4 * root.weight
      fillColor: "transparent"
      PathSvg { path: root.circle(32, 32, 14) }
    }
    ShapePath { // the sweep
      strokeColor: root.accentColor
      strokeWidth: 3.5 * root.weight
      capStyle: ShapePath.RoundCap
      fillColor: "transparent"
      PathSvg { path: "M32 32 L53.63 20.5" }
    }
    ShapePath { // the flock
      strokeColor: "transparent"
      fillColor: root.color
      fillRule: ShapePath.WindingFill
      PathSvg { path: root.sheepBody(16, 38, 0.95) + root.sheepBody(31, 49, 0.95) }
    }
    ShapePath { // the lit sheep
      strokeColor: "transparent"
      fillColor: root.accentColor
      fillRule: ShapePath.WindingFill
      PathSvg { path: root.sheepBody(34.5, 16.5, 1.0) }
    }
    ShapePath { // legs
      strokeColor: root.legs ? root.color : "transparent"
      strokeWidth: 1.8 * 0.95
      capStyle: ShapePath.RoundCap
      fillColor: "transparent"
      PathSvg { path: root.sheepLegs(16, 38, 0.95) + " " + root.sheepLegs(31, 49, 0.95) }
    }
    ShapePath {
      strokeColor: root.legs ? root.accentColor : "transparent"
      strokeWidth: 1.8
      capStyle: ShapePath.RoundCap
      fillColor: "transparent"
      PathSvg { path: root.sheepLegs(34.5, 16.5, 1.0) }
    }
  }
}
