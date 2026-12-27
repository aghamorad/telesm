import SwiftUI

@MainActor
final class Model: ObservableObject {
    @Published private(set) var devices: [Device] = []
    private(set) var labels: [String: String] = [:]
    @Published private(set) var selected: Device?
    // Last request accepted for the selected device; not an observed GPS reading.
    @Published private(set) var current: Spot?
    @Published private(set) var busy = false
    @Published private(set) var status = "Check for a USB-connected iPhone."
    @Published private(set) var isError = false

    private enum Reply {
        case inventory(Result<[Device], DeviceScanError>)
        case request(RunResult, Spot?, String)
    }
    private var visible = false
    private var generation: UInt64 = 0
    private var requiresChoice = false
    private var task: Task<Void, Never>?
    private var cancellation: RunCancellation?
    private var drained: (() -> Void)?

    deinit { cancellation?.cancel(); task?.cancel() }

    func appear() {
        guard !visible else { return }
        visible = true
        refresh() // If the previous owner is draining, finish() schedules exactly one scan.
    }

    func disappear() {
        guard visible else { return }
        visible = false
        generation &+= 1
        cancellation?.cancel()
        task?.cancel()
        selected = nil
        devices = []
        labels = [:]
        current = nil
        requiresChoice = false
        isError = false
        status = "Check for a USB-connected iPhone."
    }

    func whenDrained(_ done: @escaping () -> Void) {
        if task == nil { done() } else { drained = done }
    }

    private func start(_ message: String, work: @escaping (RunCancellation) -> Reply) {
        guard visible, task == nil else { return }
        let owner = generation
        let token = RunCancellation()
        cancellation = token
        busy = true
        isError = false
        status = message
        task = Task.detached(priority: .userInitiated) { [weak self] in
            let reply = Task.isCancelled ? nil : work(token)
            await self?.finish(reply, owner: owner)
        }
    }

    private func finish(_ reply: Reply?, owner: UInt64) {
        task = nil
        cancellation = nil
        busy = false
        let callback = drained
        drained = nil
        callback?()
        guard visible else { return }
        guard owner == generation else { refresh(); return }
        guard let reply else { return }
        switch reply {
        case .inventory(.success(let found)):
            let previous = selected?.id
            devices = found.filter(\.isUSB)
            let groups = Dictionary(grouping: devices) { $0.name + " · …" + $0.id.suffix(6) }
            labels = [:]
            for (short, group) in groups {
                for device in group {
                    labels[device.id] = group.count == 1 ? short : "\(device.name) · \(device.id)"
                }
            }
            if let previous {
                selected = devices.first { $0.id == previous }
                if selected == nil { requiresChoice = true; current = nil }
            } else if devices.count == 1, !requiresChoice {
                selected = devices[0]
            } else if devices.count > 1 {
                requiresChoice = true
            }
            status = devices.isEmpty
                ? "No USB-connected iPhone found. Connect and unlock your iPhone, then check again."
                : (selected == nil ? "Choose the USB-connected iPhone you want to use." : "Ready.")
        case .inventory(.failure(let error)):
            if selected != nil { requiresChoice = true }
            devices = []
            labels = [:]
            selected = nil
            current = nil
            isError = true
            status = error.localizedDescription
        case .request(let result, let spot, let id):
            guard selected?.id == id else { return }
            if result.ok {
                current = spot
                status = spot.map { "Tool accepted the request for \($0.city). Device location not verified." }
                    ?? "Tool accepted the clear request. Device location not verified."
            } else {
                current = nil
                isError = true
                status = Phone.readable(result, fallback: "The request failed. Check the connection.")
            }
        }
    }

    func refresh() {
        start("Checking for a connected iPhone…") { .inventory(Phone.scanDevices(cancellation: $0)) }
    }

    func select(_ id: String?) {
        guard visible, !busy, let id, let choice = devices.first(where: { $0.id == id }),
              choice.id != selected?.id else { return }
        selected = choice
        current = nil
        status = "Ready."
        isError = false
    }

    func apply(_ spot: Spot) {
        guard let device = selected else { return }
        start("Requesting \(spot.city)…") {
            .request(Phone.set(spot, device: device, cancellation: $0), spot, device.id)
        }
    }

    func reset() {
        guard let device = selected else { return }
        start("Requesting a return to real GPS…") {
            .request(Phone.clear(device: device, cancellation: $0), nil, device.id)
        }
    }
}

struct ContentView: View {
    @ObservedObject var model: Model

    private let spots: [Spot] = [.newYork, .london, .oxford]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            deviceRow
            buttons
            statusRow
            Spacer(minLength: 0)
            credit
        }
        .padding(22)
        .frame(width: 430, height: 412)
        .onAppear { model.appear() }
        .onDisappear { model.disappear() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Telesm").font(.system(size: 21, weight: .semibold))
            Text("A location spoofer for your iPhone's GPS.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private var deviceRow: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(model.selected == nil ? Color.secondary.opacity(0.5) : Color.green)
                .frame(width: 9, height: 9)
            if !model.devices.isEmpty && (model.devices.count > 1 || model.selected == nil) {
                Picker("USB iPhone", selection: Binding(get: { model.selected?.id }, set: model.select)) {
                    if model.selected == nil { Text("Choose an iPhone…").tag(nil as String?) }
                    ForEach(model.devices) { device in
                        Text(model.labels[device.id] ?? device.name).tag(Optional(device.id))
                    }
                }
                .labelsHidden()
                .accessibilityLabel("USB iPhone")
                .disabled(model.busy)
            } else {
                Text(model.selected.map { "\($0.name) · USB" } ?? "No USB iPhone selected")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Button("Check again") { model.refresh() }
                .controlSize(.small)
                .disabled(model.busy)
        }
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            ForEach(spots) { spot in
                Button {
                    model.apply(spot)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(spot.city).font(.system(size: 15, weight: .semibold))
                            Text(spot.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if model.current == spot {
                            Image(systemName: "paperplane.fill")
                                .accessibilityLabel("Last request accepted by tool")
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(model.busy || model.selected == nil)
            }

            Button("Real GPS (stop faking)") { model.reset() }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(model.busy || model.selected == nil)
        }
    }

    private var statusRow: some View {
        HStack(alignment: .top, spacing: 8) {
            if model.busy {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: model.isError ? "exclamationmark.triangle.fill" : "info.circle")
                    .foregroundStyle(model.isError ? Color.orange : Color.secondary)
            }
            Text(model.status)
                .font(.system(size: 12))
                .foregroundStyle(model.isError ? Color.orange : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var credit: some View {
        Text("Made by Morad")
            .font(.system(size: 10))
            .foregroundStyle(.tertiary)
    }
}
