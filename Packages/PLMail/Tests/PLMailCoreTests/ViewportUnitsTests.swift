import Testing

@testable import PLMailCore

@Suite("Viewport units in a message body")
struct ViewportUnitsTests {
    @Test("a wrapper a viewport tall loses that height and keeps the rest of its style")
    func inlineStyle() {
        let html = #"<div style="color:red; min-height: 100vh; padding:4px"><p>hi</p></div>"#
        #expect(ViewportUnits.drop(html) == #"<div style="color:red; padding:4px"><p>hi</p></div>"#)
    }

    @Test("dynamic, small and large viewport units go too, in either quote")
    func variants() {
        #expect(
            ViewportUnits.drop("<div style='height:100dvh;width:50svw'>x</div>")
                == "<div style=''>x</div>")
    }

    @Test("a stylesheet keeps its other declarations")
    func styleElement() {
        #expect(
            ViewportUnits.drop("<style>.a{min-height:100vh;color:red}</style><p class=a>x</p>")
                == "<style>.a{color:red}</style><p class=a>x</p>")
    }

    @Test("a body without viewport units is returned untouched")
    func untouched() {
        let html = #"<p style="height:10px">The view on 5vhs is fine as text.</p>"#
        #expect(ViewportUnits.drop(html) == html)
    }
}
