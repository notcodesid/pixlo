import RevenueCat
import SwiftUI

// Pixlo Pro's paywall, dark like the camera and the gallery: columns of photos drifting slowly behind
// the top, the plans as rows to pick from, and one button that buys the plan picked. The plans and
// their prices come from the current RevenueCat offering, so they can change in the dashboard without
// an app update; the design itself lives here.
struct PaywallScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Subscriptions.self) private var subscriptions
    @Environment(FreePhotos.self) private var freePhotos

    @State private var plans: [Plan] = []
    @State private var loadError: String?
    @State private var pickedID: String?
    @State private var isBusy = false
    @State private var message: String?

    private var picked: Plan? { plans.first { $0.id == pickedID } }

    var body: some View {
        VStack(spacing: 0) {
            PhotoColumns()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // The photos fade out at the bottom, under the heading, and dim a little at the top, under
                // the clock. They fade themselves, so no edge of them can show through.
                .mask {
                    GeometryReader { geometry in
                        // In points from the top and the bottom, kept in order on short screens.
                        let height = max(geometry.size.height, 1)
                        LinearGradient(stops: [
                            .init(color: .black.opacity(0.45), location: 0),
                            .init(color: .black, location: min(110 / height, 0.3)),
                            .init(color: .black, location: max(1 - 220 / height, 0.3)),
                            .init(color: .black.opacity(0.25), location: max(1 - 110 / height, 0.6)),
                            .init(color: .black.opacity(0), location: max(1 - 44 / height, 0.9)),
                        ], startPoint: .top, endPoint: .bottom)
                    }
                }
                .ignoresSafeArea(edges: .top)
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                heading.padding(.bottom, 20)
                planPicker.padding(.bottom, 16)
                checkout
            }
            .padding(.horizontal, 16)
            // The heading sits on the photos' fade.
            .padding(.top, -40)
        }
        .background(Color.black.ignoresSafeArea())
        .overlay(alignment: .topLeading) { closeButton.padding(.leading, 10).padding(.top, 2) }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .task { await load() }
        // Closes once Pro is active, however it got there: a purchase, a restore, or another device.
        .onChange(of: subscriptions.isPro) { _, isPro in if isPro { dismiss() } }
        .alert("Pixlo Pro", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        } message: { Text(message ?? "") }
    }

    // MARK: - Parts

    private var heading: some View {
        VStack(spacing: 8) {
            Text(freePhotos.isUsedUp ? "You’ve used all \(FreePhotos.limit)" : "Go unlimited")
                .font(.system(size: 32, weight: .bold))
                .tracking(-0.5)
                .accessibilityAddTraits(.isHeader)
            Text(subline)
                .font(.system(size: 15))
                .foregroundStyle(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
        .lineLimit(2)
        .minimumScaleFactor(0.8)
    }

    private var subline: String {
        if freePhotos.isUsedUp {
            return "Your \(FreePhotos.limit) free photos are done. Go unlimited to keep shooting."
        }
        return "Shoot as many photos as you like."
    }

    @ViewBuilder private var planPicker: some View {
        if plans.isEmpty {
            // Holds the plans' place while they load, so nothing jumps when they arrive.
            VStack(spacing: 10) {
                if let loadError {
                    Text(loadError).font(.footnote).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center)
                    Button("Try again") { Task { await load() } }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PaywallColors.lightBlue)
                } else {
                    ProgressView().tint(.white)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 3 * PlanRow.height + 2 * 8)
        } else {
            VStack(spacing: 8) {
                ForEach(plans) { plan in
                    PlanRow(plan: plan, isPicked: plan.id == pickedID) { pickedID = plan.id }
                }
            }
            .disabled(isBusy)
        }
    }

    private var checkout: some View {
        VStack(spacing: 10) {
            Button { Task { await buy() } } label: {
                ZStack {
                    if isBusy {
                        ProgressView().tint(.white)
                    } else {
                        Text(picked?.cta ?? "Go unlimited").lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 56)
                .background(PaywallColors.blue, in: Capsule())
                .opacity(picked == nil ? 0.5 : 1)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(picked == nil || isBusy)
            .accessibilityIdentifier("paywallBuyButton")
            Text(picked?.fine ?? " ")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.45))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Restore purchases") { Task { await restore() } }.disabled(isBusy)
                Text("·")
                Link("Terms", destination: Legal.termsURL)
                if let privacyURL = Legal.privacyURL {
                    Text("·")
                    Link("Privacy", destination: privacyURL)
                }
            }
            .font(.system(size: 13))
            .foregroundStyle(.white.opacity(0.55))
            .buttonStyle(.plain)
            .frame(minHeight: 30)
        }
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "xmark")
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 34, height: 34)
                .background(.black.opacity(0.5), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
        .accessibilityIdentifier("paywallCloseButton")
    }

    // MARK: - Actions

    private func load() async {
        loadError = nil
        do {
            guard let offering = try await subscriptions.currentOffering() else {
                loadError = "Plans aren’t available right now. Please try again later."
                return
            }
            plans = Plan.all(in: offering)
            if plans.isEmpty { loadError = "Plans aren’t available right now. Please try again later." }
            // Monthly is picked to start with, as in the design.
            pickedID = plans.first { $0.package.packageType == .monthly }?.id ?? plans.first?.id
        } catch {
            loadError = Subscriptions.message(for: error, otherwise: "Couldn’t load the plans. Please try again.")
        }
    }

    private func buy() async {
        guard let plan = picked, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            // A cancelled purchase returns false and leaves the paywall as it was.
            if try await subscriptions.purchase(plan.package) { dismiss() }
        } catch {
            message = Subscriptions.message(for: error, otherwise: "The purchase didn’t go through. Please try again.")
        }
    }

    private func restore() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            if try await subscriptions.restore() {
                dismiss()
            } else {
                message = "No Pixlo Pro purchase was found for this Apple Account."
            }
        } catch {
            message = Subscriptions.message(for: error, otherwise: "Couldn’t restore your purchases. Please try again.")
        }
    }
}

// MARK: - Plans

// One plan row's words, worked out from a package of the offering and its App Store price.
private struct Plan: Identifiable {
    let package: Package
    let name: String
    let per: String
    let badge: String?
    let note: String
    let cta: String
    let fine: String

    var id: String { package.identifier }
    var price: String { package.storeProduct.localizedPriceString }

    // Weekly, monthly and lifetime, in that order, for those the offering has.
    static func all(in offering: Offering) -> [Plan] {
        var plans: [Plan] = []
        if let weekly = offering.weekly {
            let price = weekly.storeProduct.localizedPriceString
            plans.append(Plan(package: weekly, name: "Weekly", per: "per week", badge: nil,
                              note: "Try it for a trip",
                              cta: "Go unlimited · \(price)/week",
                              fine: "Renews weekly until you cancel. Cancel anytime in Settings."))
        }
        if let monthly = offering.monthly {
            let price = monthly.storeProduct.localizedPriceString
            let perDay = monthly.storeProduct.localizedPricePerDay
            plans.append(Plan(package: monthly, name: "Monthly", per: "per month",
                              badge: saving(of: monthly, against: offering.weekly).map { "Save \($0)%" },
                              note: perDay.map { "About \($0) a day" } ?? "The usual pick",
                              cta: "Go unlimited · \(price)/month",
                              fine: "Renews monthly until you cancel. Cancel anytime in Settings."))
        }
        if let lifetime = offering.lifetime {
            let price = lifetime.storeProduct.localizedPriceString
            plans.append(Plan(package: lifetime, name: "Lifetime", per: "once", badge: "Best value",
                              note: "Pay once, yours forever",
                              cta: "Unlimited forever · \(price)",
                              fine: "One-time purchase. Nothing renews."))
        }
        return plans
    }

    // What paying monthly saves over a month of weekly payments, in whole percent, rounded down so the
    // badge never promises more than the prices give. Nil when it's too little to mention.
    private static func saving(of monthly: Package, against weekly: Package?) -> Int? {
        guard let weeklyPerMonth = weekly?.storeProduct.pricePerMonth?.decimalValue, weeklyPerMonth > 0 else { return nil }
        let fraction = 1 - monthly.storeProduct.price / weeklyPerMonth
        let percent = Int(floor(NSDecimalNumber(decimal: fraction * 100).doubleValue))
        return percent >= 5 ? percent : nil
    }
}

// A plan to pick: a round check, the plan's name with its badge and a short note, and its price.
// The picked one has the blue edge, as a picked composition has under the camera.
private struct PlanRow: View {
    static let height: CGFloat = 64

    let plan: Plan
    let isPicked: Bool
    let pick: () -> Void

    var body: some View {
        Button(action: pick) {
            HStack(spacing: 14) {
                ZStack {
                    if isPicked {
                        Circle().fill(PaywallColors.blue)
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                    } else {
                        Circle().strokeBorder(.white.opacity(0.3), lineWidth: 1.5)
                    }
                }
                .frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(plan.name).font(.system(size: 16, weight: .semibold))
                        if let badge = plan.badge {
                            Text(badge)
                                .font(.system(size: 11, weight: .bold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(PaywallColors.blue, in: Capsule())
                                .fixedSize()
                        }
                    }
                    Text(plan.note).font(.system(size: 13)).foregroundStyle(.white.opacity(0.55))
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(plan.price).font(.system(size: 17, weight: .bold))
                    Text(plan.per).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .frame(height: Self.height)
            .background(PaywallColors.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(isPicked ? PaywallColors.blue : .white.opacity(0.08), lineWidth: isPicked ? 2 : 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.12), value: isPicked)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(plan.name), \(plan.price) \(plan.per)")
        .accessibilityValue([plan.badge, plan.note].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - The photos

// Three columns of photos behind the top of the paywall, moving all the time: the side columns rise and
// the middle one falls, each in an endless loop (every column holds its photos twice, and moves on by
// one set). The beach photo carries the guide's thirds and its green corners around the man, the way
// Pixlo framed it. With Reduce Motion the columns stay still.
private struct PhotoColumns: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date.now

    private struct Tile: Hashable {
        let image: String
        // Height over width.
        let aspect: CGFloat
        var isGuided = false
    }

    private struct Column {
        let tiles: [Tile]
        let rises: Bool
        // How far into its loop the column starts, in seconds, so the columns don't line up.
        let lead: Double
    }

    private static let columns: [Column] = [
        Column(tiles: [Tile(image: "Paywall/Girl", aspect: 4 / 3), Tile(image: "Welcome/W28", aspect: 2 / 3),
                       Tile(image: "Paywall/Rails", aspect: 1), Tile(image: "Welcome/W17", aspect: 2 / 3),
                       Tile(image: "Paywall/Castle", aspect: 4 / 3)],
               rises: true, lead: 5),
        Column(tiles: [Tile(image: "Welcome/W26", aspect: 2 / 3), Tile(image: "Paywall/Santorini", aspect: 1),
                       Tile(image: "Paywall/Beach", aspect: 4 / 3, isGuided: true), Tile(image: "Welcome/W38", aspect: 2 / 3),
                       Tile(image: "Paywall/Couple", aspect: 1)],
               rises: false, lead: 0),
        Column(tiles: [Tile(image: "Paywall/Pier", aspect: 4 / 3), Tile(image: "Welcome/W23", aspect: 2 / 3),
                       Tile(image: "Paywall/Canal", aspect: 1), Tile(image: "Welcome/W14", aspect: 2 / 3),
                       Tile(image: "Welcome/W36", aspect: 2 / 3), Tile(image: "Welcome/W35", aspect: 2 / 3)],
               rises: true, lead: 13),
    ]

    private static let gap: CGFloat = 8
    // Points a second on a 390-point-wide screen; wider screens move as much faster as their photos are bigger.
    private static let speed: Double = 20

    var body: some View {
        GeometryReader { geometry in
            let width = ((geometry.size.width - 2 * 12 - 2 * Self.gap) / 3).rounded(.down)
            let speed = Self.speed * geometry.size.width / 390
            TimelineView(.animation(paused: reduceMotion)) { timeline in
                let elapsed = reduceMotion ? 0 : timeline.date.timeIntervalSince(start)
                HStack(alignment: .top, spacing: Self.gap) {
                    ForEach(Self.columns.indices, id: \.self) { index in
                        let column = Self.columns[index]
                        let loop = column.tiles.reduce(0) { $0 + height(of: $1, width: width) + Self.gap }
                        let moved = ((column.lead + elapsed) * speed).truncatingRemainder(dividingBy: loop)
                        VStack(spacing: Self.gap) {
                            ForEach(0..<2, id: \.self) { _ in
                                ForEach(column.tiles, id: \.self) { tile in photo(tile, width: width) }
                            }
                        }
                        .offset(y: column.rises ? -moved : moved - loop)
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
            }
        }
        .clipped()
    }

    private func height(of tile: Tile, width: CGFloat) -> CGFloat {
        (width * tile.aspect).rounded()
    }

    private func photo(_ tile: Tile, width: CGFloat) -> some View {
        Color(white: 0.12)
            .frame(width: width, height: height(of: tile, width: width))
            .overlay { Image(tile.image).resizable().scaledToFill() }
            .overlay { if tile.isGuided { GuideMarks() } }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// The guide over the beach photo: the rule of thirds, and green corners around the man on the right
// third.
private struct GuideMarks: View {
    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack(alignment: .topLeading) {
                Thirds().stroke(.white.opacity(0.55), lineWidth: 1)
                Corners(length: 8)
                    .stroke(PaywallColors.green, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .frame(width: size.width * 0.22, height: size.height * 0.35)
                    .offset(x: size.width * 0.49, y: size.height * 0.37)
            }
        }
    }
}

private struct Thirds: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for third in [1.0 / 3, 2.0 / 3] {
            let x = rect.minX + rect.width * third, y = rect.minY + rect.height * third
            path.move(to: CGPoint(x: x, y: rect.minY))
            path.addLine(to: CGPoint(x: x, y: rect.maxY))
            path.move(to: CGPoint(x: rect.minX, y: y))
            path.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        return path
    }
}

// Four corner marks, each `length` long along both edges.
private struct Corners: Shape {
    let length: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let corners: [(CGPoint, CGFloat, CGFloat)] = [
            (CGPoint(x: rect.minX, y: rect.minY), 1, 1), (CGPoint(x: rect.maxX, y: rect.minY), -1, 1),
            (CGPoint(x: rect.minX, y: rect.maxY), 1, -1), (CGPoint(x: rect.maxX, y: rect.maxY), -1, -1),
        ]
        for (corner, dx, dy) in corners {
            path.move(to: CGPoint(x: corner.x + dx * length, y: corner.y))
            path.addLine(to: corner)
            path.addLine(to: CGPoint(x: corner.x, y: corner.y + dy * length))
        }
        return path
    }
}

private enum PaywallColors {
    static let blue = Color(red: 0, green: 0x31 / 255, blue: 0xE2 / 255)
    // A lighter blue for words on black.
    static let lightBlue = Color(red: 0x4D / 255, green: 0x7B / 255, blue: 1)
    static let card = Color(red: 0x1C / 255, green: 0x1C / 255, blue: 0x1E / 255)
    static let green = Color(red: 0x34 / 255, green: 0xC7 / 255, blue: 0x59 / 255)
}

#Preview {
    PaywallScreen()
        .environment(Subscriptions())
        .environment(FreePhotos())
}
