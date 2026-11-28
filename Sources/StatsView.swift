import SwiftUI

// MARK: - Stats screen (Stats.dc.html)

/// Four figures, the day by hour, and where the time went. Full window width.
struct StatsScreen: View {
    let model: StatsScreenModel

    var body: some View {
        // The screen takes the space the window gives it: the chart grows
        // with the height and the places column with the width. It scrolls
        // only when the window is too short for the chart's minimum.
        GeometryReader { geo in
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HStack(spacing: 12) {
                    ForEach(model.figures) { FigureTile(figure: $0) }
                }
                HStack(alignment: .top, spacing: 32) {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionLabel("AGENT TIME RUNNING, BY HOUR")
                        HourChart(model: model)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    VStack(alignment: .leading, spacing: 18) {
                        SectionLabel("WHERE THE TIME WENT")
                        if model.places.isEmpty {
                            Text("No running time in this period.")
                                .font(Theme.font(13))
                                .foregroundColor(Theme.text3)
                        }
                        ForEach(model.places) { PlaceRow(place: $0) }
                    }
                    .frame(width: max(320, (geo.size.width * 0.28).rounded()), alignment: .leading)
                }
                .frame(maxHeight: .infinity, alignment: .top)
                Text("Counted from the session events the app already records.")
                    .font(Theme.font(13))
                    .foregroundColor(Theme.text3)
                    .frame(height: 20)
            }
            .padding(.top, 24)
            .padding(.horizontal, 28)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .topLeading)
        }
        }
        .background(Theme.ground)
    }
}

private struct FigureTile: View {
    let figure: StatsScreenModel.Figure

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(figure.title)
                .font(Theme.font(12))
                .foregroundColor(Theme.text2)
                .frame(height: 16)
            Text(figure.value)
                .font(Theme.font(26).monospacedDigit())
                .foregroundColor(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(height: 34)
            Text(figure.comparison)
                .font(Theme.font(12).monospacedDigit())
                .foregroundColor(Theme.text3)
                .lineLimit(1)
                .frame(height: 16)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous).fill(Theme.raised))
        .accessibilityElement(children: .combine)
    }
}

/// Twenty-four bars; the hour that held the most is accent and carries its
/// value, every bar tells its own on hover.
private struct HourChart: View {
    let model: StatsScreenModel
    /// The plot is never shorter than this; above it, it takes what is given.
    private let minHeight: CGFloat = 240

    var body: some View {
        let peak = CGFloat(model.hourMinutes.max() ?? 0)
        VStack(alignment: .leading, spacing: 12) {
            GeometryReader { plot in
            let height = plot.size.height
            let tallest = max(0, height - 40)
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<24, id: \.self) { hour in
                    let minutes = CGFloat(model.hourMinutes[hour])
                    let isPeak = hour == model.peakHour
                    VStack(spacing: 4) {
                        Spacer(minLength: 0)
                        if isPeak {
                            Text(Durations.figure(Double(minutes) * 60))
                                .font(Theme.font(11).monospacedDigit())
                                .foregroundColor(Theme.text)
                                .fixedSize()
                                .frame(height: 14)
                        }
                        BarTop(radius: 4)
                            .fill(isPeak ? Theme.accent : Theme.chartGrey)
                            .frame(height: peak > 0 ? (minutes / peak * tallest).rounded() : 0)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: height)
                    .contentShape(Rectangle())
                    .help(model.hourTip(hour))
                }
            }
            .frame(height: height)
            }
            .frame(minHeight: minHeight, maxHeight: .infinity)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairlineFloating).frame(height: 1) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(summary)
            HStack {
                ForEach(["00", "06", "12", "18", "23"], id: \.self) { label in
                    Text(label)
                    if label != "23" { Spacer(minLength: 0) }
                }
            }
            .font(Theme.font(12).monospacedDigit())
            .foregroundColor(Theme.text3)
            .frame(height: 16)
        }
    }

    private var summary: String {
        guard let hour = model.peakHour else { return "No running time in this period." }
        return "Agent running time per hour. Peak: " + model.hourTip(hour) + "."
    }
}

/// A bar: square at the baseline, rounded at the top.
private struct BarTop: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.width / 2, rect.height)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

private struct PlaceRow: View {
    let place: StatsScreenModel.Place

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(place.name)
                    .font(Theme.font(14))
                    .foregroundColor(Theme.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(place.time)
                    .font(Theme.font(13).monospacedDigit())
                    .foregroundColor(Theme.text2)
            }
            .frame(height: 20)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.card)
                    Capsule().fill(Theme.chartOrange)
                        .frame(width: max(8, (geo.size.width * place.fraction).rounded()))
                }
            }
            .frame(height: 8)
        }
        .accessibilityElement(children: .combine)
    }
}
