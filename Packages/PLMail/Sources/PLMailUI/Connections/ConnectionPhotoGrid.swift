#if os(iOS)

import JMAPKit
import PLMailCore
import SwiftUI

/// A photo library: photos edge to edge under the day they were taken, no
/// names, a check on what is chosen.
struct ConnectionPhotoGrid: View {
    let browser: ConnectionBrowser
    let connections: Connections
    let thumbnails: ConnectionThumbnails
    let palette: ThemePalette

    var body: some View {
        ScrollView {
            ForEach(browser.entries.filter(\.isFolder)) { album in
                Button {
                    browser.open(album)
                } label: {
                    Label(album.name, systemImage: "rectangle.stack")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 80), spacing: 2)],
                alignment: .leading, spacing: 2
            ) {
                ForEach(browser.days()) { day in
                    Section {
                        ForEach(day.photos) { tile($0) }
                    } header: {
                        if let date = day.day {
                            Text(Self.heading(date))
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12)
                                .padding(.top, 14)
                                .padding(.bottom, 6)
                                .accessibilityAddTraits(.isHeader)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            if browser.hasMore { ConnectionNextPage(browser: browser) }
        }
        // Beside the month bar a scroll view takes only what one tile needs.
        .frame(maxWidth: .infinity)
    }

    /// "Wed, 3 Dec", with the year once it is not this one.
    static func heading(_ day: Date) -> String {
        let style = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated)
        return day.formatted(
            Calendar.current.isDate(day, equalTo: .now, toGranularity: .year)
                ? style : style.year())
    }

    private func tile(_ photo: IntegrationEntry) -> some View {
        let isChosen = browser.isChosen(photo)

        return Button {
            browser.toggle(photo)
        } label: {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    ZStack {
                        palette.sunken.color
                        Image(systemName: photo.isVideo ? "film" : "photo")
                            .foregroundStyle(palette.inkFaint.color)
                        ConnectionThumbnail(
                            entry: photo, source: browser.source, connections: connections,
                            cache: thumbnails)
                    }
                    .clipShape(.rect(cornerRadius: isChosen ? 10 : 0))
                    .padding(isChosen ? 9 : 0)
                }
                .background(isChosen ? palette.accent.color.opacity(0.2) : .clear)
                .clipped()
                .overlay(alignment: .topTrailing) {
                    if photo.isVideo {
                        Image(systemName: "play.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .black.opacity(0.45))
                            .padding(6)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if isChosen {
                        Image(systemName: "checkmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, palette.accent.color)
                            .font(.title3)
                            .padding(4)
                    } else if browser.chosen.isEmpty == false {
                        Image(systemName: "circle")
                            .foregroundStyle(.white)
                            .shadow(radius: 2)
                            .font(.title3)
                            .padding(4)
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            Text(verbatim: photo.name)
                + (photo.isVideo ? Text(verbatim: ", ") + Text(.ui("Video")) : Text(verbatim: ""))
        )
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// The library's months down its side, each as tall as its share of the
/// photos. Touched or dragged along, it names the month under the finger;
/// letting go opens the library there.
struct ConnectionMonthBar: View {
    let months: [IntegrationMonth]
    let current: IntegrationMonth?
    let palette: ThemePalette
    let onOpen: (IntegrationMonth) -> Void

    @State private var pointed: IntegrationMonth?

    private var total: Int { max(months.reduce(0) { $0 + $1.count }, 1) }

    var body: some View {
        GeometryReader { bar in
            let marks = marks(in: bar.size.height)

            ZStack(alignment: .top) {
                Color.clear
                ForEach(marks.filter(\.showsYear), id: \.month.id) { mark in
                    Text(verbatim: mark.month.label)
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted.color)
                        .offset(y: mark.top)
                }
                if let mark = marks.first(where: { $0.month == current }) {
                    Capsule()
                        .fill(palette.accent.color)
                        .frame(width: 4, height: 14)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .offset(y: mark.top)
                }
                if let mark = marks.first(where: { $0.month == pointed }) {
                    Text(verbatim: mark.month.displayName)
                        .font(.caption.weight(.medium))
                        .fixedSize()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.regularMaterial, in: .capsule)
                        .offset(x: -92, y: mark.top)
                }
            }
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { pointed = month(at: $0.location.y, in: bar.size.height) }
                    .onEnded {
                        pointed = nil
                        onOpen(month(at: $0.location.y, in: bar.size.height))
                    })
        }
        .frame(width: 40)
        .padding(.vertical, 8)
        // A bar to drag along is nothing to somebody who cannot see it; a menu
        // of the same months is.
        .accessibilityRepresentation {
            Menu(.ui("Go to a month")) {
                ForEach(months) { month in
                    Button(month.displayName) { onOpen(month) }
                }
            }
        }
    }

    private struct Mark {
        var month: IntegrationMonth
        var top: CGFloat
        var showsYear: Bool
    }

    /// A year is written where it begins, unless it would land on the one
    /// before.
    private func marks(in height: CGFloat) -> [Mark] {
        var marks: [Mark] = []
        var before = 0
        var year: (label: String, top: CGFloat)?
        for month in months {
            let top = height * CGFloat(before) / CGFloat(total)
            before += month.count
            let showsYear = month.label != year?.label && top - (year?.top ?? -100) > 16
            if showsYear { year = (month.label, top) }
            marks.append(Mark(month: month, top: top, showsYear: showsYear))
        }
        return marks
    }

    private func month(at y: CGFloat, in height: CGFloat) -> IntegrationMonth {
        let target = CGFloat(total) * min(max(y / max(height, 1), 0), 1)
        var before = 0
        for month in months {
            before += month.count
            if CGFloat(before) >= target { return month }
        }
        return months[months.count - 1]
    }
}

#endif
