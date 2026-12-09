import RevenueCat
import SwiftUI

// Pixlo Pro's paywall, drawn like the rest of the app: a loose pile of prints, hand-drawn plan cards
// and handwritten notes. The plans and their prices come from the current RevenueCat offering, so they
// can change in the dashboard without an app update; the design itself lives here.
struct PaywallScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Subscriptions.self) private var subscriptions
    @Environment(FreePhotos.self) private var freePhotos

    @State private var plans: [Plan] = []
    @State private var loadError: String?
    @State private var pickedID: String?
    @State private var isBusy = false
    @State private var message: String?

    // Terms of Use: Apple's standard licence agreement, which applies when an app doesn't have its own.
    private static let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    // Pixlo's privacy policy. Set it before release: the App Store asks for it next to subscriptions.
    private static let privacyURL: URL? = nil

    private var picked: Plan? { plans.first { $0.id == pickedID } }

    var body: some View {
        VStack(spacing: 0) {
            PrintPile(taken: freePhotos.taken, remaining: freePhotos.remaining)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityHidden(true)
            VStack(spacing: 12) {
                heading
                planPicker
                checkout
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 4)
        }
        .background(Color.white.ignoresSafeArea())
        .overlay(alignment: .topLeading) { closeButton.padding(.leading, 12).padding(.top, 6) }
        .foregroundStyle(Paywall.text)
        .environment(\.colorScheme, .light)
        .preferredColorScheme(.light)
        .task { await load() }
        // Closes once Pro is active, however it got there: a purchase, a restore, or another device.
        .onChange(of: subscriptions.isPro) { _, isPro in if isPro { dismiss() } }
        .alert("Pixlo Pro", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        } message: { Text(message ?? "") }
    }

    // MARK: - Parts

    private var heading: some View {
        VStack(spacing: 6) {
            Text(freePhotos.isUsedUp ? "You’ve used all \(FreePhotos.limit)" : "Go unlimited")
                .font(.system(size: 28, weight: .heavy))
                .tracking(-0.5)
                .accessibilityAddTraits(.isHeader)
            Text(subline)
                .font(.system(size: 14))
                .foregroundStyle(Paywall.gray)
        }
        .multilineTextAlignment(.center)
        .lineLimit(2)
        .minimumScaleFactor(0.8)
        .padding(.top, 4)
    }

    private var subline: String {
        if freePhotos.isUsedUp {
            return "Your \(FreePhotos.limit) free photos are done. Go unlimited to keep shooting."
        }
        let left = freePhotos.remaining
        return "\(left) of your \(FreePhotos.limit) free \(left == 1 ? "photo" : "photos") left. Pro takes the limit away."
    }

    @ViewBuilder private var planPicker: some View {
        if plans.isEmpty {
            // Holds the plans' place while they load, so nothing jumps when they arrive.
            VStack(spacing: 10) {
                if let loadError {
                    Text(loadError).font(.footnote).foregroundStyle(Paywall.gray).multilineTextAlignment(.center)
                    Button("Try again") { Task { await load() } }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Paywall.ink)
                } else {
                    ProgressView().tint(Paywall.ink)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 140)
        } else {
            VStack(spacing: 8) {
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(plans) { plan in PointerNote(text: plan.note, angle: plan.noteAngle) }
                }
                .accessibilityHidden(true)
                HStack(spacing: 8) {
                    ForEach(plans) { plan in
                        PlanCard(plan: plan, isPicked: plan.id == pickedID) { pickedID = plan.id }
                    }
                }
                .disabled(isBusy)
            }
        }
    }

    private var checkout: some View {
        VStack(spacing: 6) {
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
                .frame(height: 54)
                .background(Paywall.ink, in: RoundedRectangle(cornerRadius: 10))
                .overlay { DoodleRect(seed: 3).stroke(Paywall.ink, style: StrokeStyle(lineWidth: 3, lineCap: .round)) }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(picked == nil || isBusy)
            .accessibilityIdentifier("paywallBuyButton")
            Text(picked?.fine ?? " ")
                .font(.system(size: 11))
                .foregroundStyle(Paywall.gray)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 22) {
                Button("Restore") { Task { await restore() } }.disabled(isBusy)
                Link("Terms", destination: Self.termsURL)
                if let privacyURL = Self.privacyURL { Link("Privacy", destination: privacyURL) }
            }
            .font(.system(size: 12))
            .foregroundStyle(Paywall.gray)
            .buttonStyle(.plain)
            .frame(minHeight: 28)
        }
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            DoodleCross()
                .stroke(Paywall.text, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                .frame(width: 16, height: 16)
                .frame(width: 40, height: 40)
                .background(.white.opacity(0.85), in: Circle())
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
            loadError = Subscriptions.message(for: error) ?? "Couldn’t load the plans."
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
            message = Subscriptions.message(for: error)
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
            message = Subscriptions.message(for: error)
        }
    }
}

// MARK: - Plans

// One plan card's words, worked out from a package of the offering and its App Store price.
private struct Plan: Identifiable {
    let package: Package
    let name: String
    let per: String
    let badge: String?
    let note: String
    let noteAngle: Double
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
                              note: "try it for a trip", noteAngle: -3,
                              cta: "Go unlimited · \(price)/week",
                              fine: "Renews weekly until you cancel. Cancel anytime in Settings."))
        }
        if let monthly = offering.monthly {
            let price = monthly.storeProduct.localizedPriceString
            let perDay = monthly.storeProduct.localizedPricePerDay
            plans.append(Plan(package: monthly, name: "Monthly", per: "per month",
                              badge: saving(of: monthly, against: offering.weekly).map { "Save \($0)%" },
                              note: perDay.map { "about \($0) a day" } ?? "the usual pick", noteAngle: 2,
                              cta: "Go unlimited · \(price)/month",
                              fine: "Renews monthly until you cancel. Cancel anytime in Settings."))
        }
        if let lifetime = offering.lifetime {
            let price = lifetime.storeProduct.localizedPriceString
            plans.append(Plan(package: lifetime, name: "Lifetime", per: "pay once", badge: "Best value",
                              note: "pay once, yours forever", noteAngle: -2,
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

private struct PlanCard: View {
    let plan: Plan
    let isPicked: Bool
    let pick: () -> Void

    var body: some View {
        Button(action: pick) {
            VStack(spacing: 1) {
                Text(plan.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Paywall.gray)
                Text(plan.price).font(.system(size: 24, weight: .heavy))
                Text(plan.per).font(.system(size: 11)).foregroundStyle(Paywall.gray)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .frame(height: 92)
            .background(isPicked ? Paywall.tint : .white, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                DoodleRect(seed: isPicked ? 7 : 2)
                    .stroke(isPicked ? Paywall.ink : Paywall.faint, style: StrokeStyle(lineWidth: isPicked ? 3 : 2, lineCap: .round))
                    .padding(1)
            }
            .overlay(alignment: .top) {
                if let badge = plan.badge {
                    Text(badge)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Paywall.ink, in: Capsule())
                        .fixedSize()
                        .offset(y: -10)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.12), value: isPicked)
        .accessibilityLabel("\(plan.name), \(plan.price) \(plan.per)")
        .accessibilityValue(plan.badge ?? "")
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}

// A handwritten note over a plan, with an arrow down to it.
private struct PointerNote: View {
    let text: String
    let angle: Double

    var body: some View {
        VStack(spacing: 0) {
            Text(text)
                .font(Paywall.hand(19))
                .foregroundStyle(Paywall.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .rotationEffect(.degrees(angle))
            PointerArrow()
                .stroke(Paywall.ink, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                .frame(width: 10, height: 18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 20)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - The pile of prints

// The photos the design shows, as a loose pile of prints, with the last one taken on top: grid lines,
// the guide's green corners and a handwritten caption, the way Pixlo framed it.
private struct PrintPile: View {
    let taken: Int
    let remaining: Int

    // The design's space. Each print is placed by its left and top there, with its picture's size and
    // its tilt; on screen, positions stretch to fill the space and sizes keep their proportions.
    private static let size = CGSize(width: 390, height: 440)

    private struct Item: Hashable {
        let image: String
        let x, y, width, height, angle: CGFloat
    }

    private static let items: [Item] = [
        Item(image: "Pier", x: 12, y: 50, width: 104, height: 139, angle: -9),
        Item(image: "Girl", x: 274, y: 40, width: 100, height: 133, angle: 8),
        Item(image: "Castle", x: 30, y: 200, width: 98, height: 98, angle: 7),
        Item(image: "Canal", x: 262, y: 200, width: 98, height: 98, angle: -7),
        Item(image: "Rails", x: 14, y: 334, width: 96, height: 96, angle: -5),
        Item(image: "Santorini", x: 148, y: 346, width: 92, height: 92, angle: 4),
        Item(image: "Couple", x: 278, y: 330, width: 96, height: 96, angle: 6),
    ]

    var body: some View {
        GeometryReader { geometry in
            let sx = geometry.size.width / Self.size.width
            let sy = geometry.size.height / Self.size.height
            let s = min(sx, sy)
            ZStack {
                ForEach(Self.items, id: \.self) { item in
                    PhotoPrint(image: item.image, width: item.width * s, height: item.height * s, scale: s)
                        .rotationEffect(.degrees(item.angle))
                        .position(x: (item.x + 6 + item.width / 2) * sx, y: (item.y + 6 + item.height / 2) * sy)
                }
                LastPrint(caption: caption, isDone: taken > 0, scale: s)
                    .rotationEffect(.degrees(2))
                    .position(x: (120 + 81) * sx, y: (36 + 118) * sy)
                Text(remaining == 0 ? "that’s all \(FreePhotos.limit)!" : "\(remaining) free left")
                    .font(Paywall.hand(24 * s))
                    .foregroundStyle(Paywall.ink)
                    .fixedSize()
                    .rotationEffect(.degrees(-3))
                    .position(x: 205 * sx, y: 300 * sy)
            }
        }
        .clipped()
    }

    private var caption: String { "photo \(min(max(taken, 1), FreePhotos.limit))" }
}

private struct PhotoPrint: View {
    let image: String
    let width: CGFloat
    let height: CGFloat
    let scale: CGFloat

    var body: some View {
        Image("Paywall/\(image)")
            .resizable()
            .scaledToFill()
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 2))
            .padding(6 * scale)
            .background(Paywall.paper, in: RoundedRectangle(cornerRadius: 3))
            .shadow(color: Paywall.shadow, radius: 6 * scale, y: 4 * scale)
    }
}

// The print on top: the photo just taken, with the thirds and the guide's green corners over it.
private struct LastPrint: View {
    let caption: String
    let isDone: Bool
    let scale: CGFloat

    var body: some View {
        let s = scale
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                Image("Paywall/Beach")
                    .resizable()
                    .scaledToFill()
                    .frame(width: 150 * s, height: 200 * s)
                ThirdsGrid()
                    .stroke(.white.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                DoodleCorners(length: 12 * s, seed: 6)
                    .stroke(Paywall.green, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    .frame(width: 32 * s, height: 70 * s)
                    .offset(x: 74.5 * s, y: 73.5 * s)
            }
            .frame(width: 150 * s, height: 200 * s)
            .clipShape(RoundedRectangle(cornerRadius: 2))
            HStack(spacing: 4 * s) {
                Text(caption).font(Paywall.hand(20 * s))
                if isDone {
                    DoodleCheck()
                        .stroke(Paywall.green, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                        .frame(width: 15 * s, height: 11 * s)
                }
            }
            .foregroundStyle(Paywall.ink)
            .frame(height: 30 * s)
        }
        .padding([.horizontal, .top], 6 * s)
        .background(Paywall.paper, in: RoundedRectangle(cornerRadius: 3))
        .shadow(color: Paywall.shadow, radius: 6 * s, y: 4 * s)
    }
}

// MARK: - Drawing

private enum Paywall {
    static let ink = Color(red: 0, green: 0x31 / 255, blue: 0xE2 / 255)
    static let text = Color(red: 0x0B / 255, green: 0x1A / 255, blue: 0x4A / 255)
    static let gray = Color(red: 0x4B / 255, green: 0x55 / 255, blue: 0x63 / 255)
    static let faint = Color(red: 0xC7 / 255, green: 0xCF / 255, blue: 0xE8 / 255)
    static let tint = Color(red: 0xEE / 255, green: 0xF2 / 255, blue: 0xFF / 255)
    static let paper = Color(red: 0xFA / 255, green: 0xFA / 255, blue: 0xF7 / 255)
    static let green = Color(red: 0x34 / 255, green: 0xC7 / 255, blue: 0x59 / 255)
    static let shadow = Color(red: 0, green: 20 / 255, blue: 90 / 255).opacity(0.18)

    // Caveat, bundled with the app, for the handwritten notes.
    static func hand(_ size: CGFloat) -> Font { .custom("Caveat-Bold", fixedSize: size) }
}

// The rule of thirds, as two hand-drawn lines each way.
private struct ThirdsGrid: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for (index, third) in [1.0 / 3, 2.0 / 3].enumerated() {
            let x = rect.minX + rect.width * third, y = rect.minY + rect.height * third
            path.addDoodleLine(from: CGPoint(x: x, y: rect.minY), to: CGPoint(x: x, y: rect.maxY), seed: 1.1 + Double(index))
            path.addDoodleLine(from: CGPoint(x: rect.minX, y: y), to: CGPoint(x: rect.maxX, y: y), seed: 3.3 + Double(index))
        }
        return path
    }
}

// A tick in two strokes.
private struct DoodleCheck: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y) }
        var path = Path()
        path.addDoodleLine(from: point(0, 0.5), to: point(0.36, 0.95), seed: 0.8)
        path.addDoodleLine(from: point(0.36, 0.95), to: point(1, 0), seed: 1.9)
        return path
    }
}

// The close button's ×.
private struct DoodleCross: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y) }
        var path = Path()
        path.addDoodleLine(from: point(0.12, 0.1), to: point(0.86, 0.9), seed: 0.5)
        path.addDoodleLine(from: point(0.9, 0.14), to: point(0.1, 0.86), seed: 2.6)
        return path
    }
}

// A short arrow leaning down to the left, from a note to its plan.
private struct PointerArrow: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y) }
        let tip = point(0.1, 1)
        var path = Path()
        path.addDoodleLine(from: point(0.95, 0), to: tip, seed: 1.2)
        path.addDoodleLine(from: tip, to: point(0, 0.6), seed: 2.4)
        path.addDoodleLine(from: tip, to: point(0.7, 0.8), seed: 3.7)
        return path
    }
}

#Preview {
    PaywallScreen()
        .environment(Subscriptions())
        .environment(FreePhotos())
}
