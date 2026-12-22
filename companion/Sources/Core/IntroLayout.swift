import CoreGraphics

// The introduction's geometry (IntroWheel.swift, WelcomeView.swift): where its wheel goes on a screen and how large, where the wheel's chips sit on
// each page, and which pages have come in. Pure, so companion/tests checks it on the devices' own sizes.

enum IntroLayout {
    static let pages = 4
    /// The room the row of Back, the dots and Next takes at the foot.
    static let footer: CGFloat = 84
    /// Smaller than this the wheel says nothing: it is left out, and the page has the room.
    static let smallest: CGFloat = 96

    struct Place: Equatable {
        /// The wheel is beside the pages (an iPhone on its side, an iPad on its side), else above them.
        var beside: Bool
        /// Its side; 0: no room for it.
        var side: CGFloat
    }

    /// The share of the height each page leaves the wheel: the first page is the wheel's own, the look and the library have more to show.
    private static let shares: [CGFloat] = [0.3, 0.18, 0.26, 0.19]

    /// Where the wheel goes in `size` (inside the safe area). `page` nil: the same side on every page, for a motion in which nothing travels.
    /// `largeText`: an accessibility text size, whose words need a phone's whole screen.
    static func place(in size: CGSize, page: Int?, largeText: Bool) -> Place {
        let beside = size.width >= 640 && size.width > size.height * 1.2
        if largeText, min(size.width, size.height) < 600 { return Place(beside: beside, side: 0) }
        var side: CGFloat
        if beside {
            side = min(size.width * 0.34, size.height - footer - 32, 360)
        } else {
            let share = page.map { shares[min(max($0, 0), shares.count - 1)] } ?? 0.18
            side = min(size.width * 0.6, (size.height - footer) * share, 300)
        }
        if largeText { side *= 0.7 }
        return Place(beside: beside, side: side < smallest ? 0 : side.rounded(.down))
    }

    /// A chip's seat on the wheel's inner ring: its angle (degrees, 0 at the right, clockwise) and whether it is out on this page. The four chips
    /// are the same ones on every page: they change seat, so what the person followed on one page is there on the next.
    struct Seat: Equatable {
        var angle: Double
        var isOut: Bool
    }

    static func seat(_ slot: Int, page: Int, chosen: Int) -> Seat {
        switch page {
        case 0: Seat(angle: [-90, 30, 150, 270][slot], isOut: slot < 3)                       // the three things the app does
        case 1: Seat(angle: -90 + 90 * Double(slot - chosen), isOut: true)                     // the four looks, the chosen one at the top
        case 2: Seat(angle: [180, 0, 90, 270][slot], isOut: slot < 2)                         // the Mac and the phone, the code between them
        default: Seat(angle: [-150, -90, -30, 90][slot], isOut: slot < 3)                     // what goes into the folder
        }
    }

    /// The last page that has come in: a page comes in once about a third of it is on screen, and stays in, so going back shows it as it was left.
    static func reached(_ before: Int, progress: CGFloat) -> Int {
        max(before, min(Int((progress - 0.35).rounded(.up)), pages - 1))
    }
}
