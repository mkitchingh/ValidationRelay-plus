//
//  HealthMonitor.swift
//  ValidationRelay
//
//  Optional alerting through a heartbeat service such as healthchecks.io.
//
//  While the relay is connected and registered, the app checks in with the
//  configured URL every 5 minutes. If the check-ins stop (relay disconnected,
//  app closed or killed, phone off or offline), the service notices the
//  silence and sends an alert. For problems the app can see while it is still
//  running, it calls the same URL with /fail appended and a short reason, so
//  the alert goes out right away. Each problem is reported once; normal
//  check-ins resume when it clears, which marks the check as up again.
//
//  Leaving the URL empty turns all of this off.
//

import Foundation

final class HealthMonitor: ObservableObject {
    static let shared = HealthMonitor()
    static let urlKey = "heartbeatURL"

    /// One line for the settings screen.
    @Published private(set) var status: String = ""

    /// Writes to the app's Log screen. Set by the relay manager.
    var log: ((String, Bool) -> Void)?

    private enum Incident: Hashable {
        case validation, identifiers, newCode, unstable
    }

    private let checkInInterval: TimeInterval = 5 * 60
    /// More than this many connection drops inside `unstableWindow` is reported.
    private let unstableDropLimit = 3
    private let unstableWindow: TimeInterval = 10 * 60
    /// One-off events (like a new registration code) hold the check down this long.
    private let eventHold: TimeInterval = 10 * 60
    private let validationFailureLimit = 2
    /// While a validation alert is active, retry generation this often to see if it recovered.
    private let validationRetest: TimeInterval = 10 * 60
    private var lastValidationRetest: Date?

    private var timer: Timer?
    private var connected = false
    private var isRegistered = false
    private var drops: [Date] = []
    /// iOS pauses the app in the background, which drops the connection.
    /// Those drops, and the reconnect after coming back, aren't instability.
    private var appActive = true
    private var activeSince = Date()
    private let resumeGrace: TimeInterval = 60
    private var validationFailures = 0
    private var problems: [Incident: (reason: String, since: Date)] = [:]
    private var reported: Set<Incident> = []

    private let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        return f
    }()

    private init() {}

    // MARK: - Settings

    /// The configured URL, or nil when alerting is off or the URL isn't usable.
    var baseURL: URL? {
        let text = (UserDefaults.standard.string(forKey: Self.urlKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty,
              let url = URL(string: text),
              url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false else {
            return nil
        }
        return url
    }

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: checkInInterval, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    /// Checks in right away, whatever the relay's state, and reports the result.
    func sendTest() {
        guard let url = baseURL else {
            status = "Enter an https:// check URL first"
            return
        }
        // A normal check-in would mark the check as up while a problem is
        // still active, and the next quiet period would send a second alert.
        if let problem = activeProblem {
            status = "Alert active, test not sent: \(problem.reason)"
            return
        }
        status = "Sending test…"
        send(url: url, reason: nil) { [weak self] error in
            guard let self else { return }
            if let error {
                self.status = "Test failed: \(error)"
            } else {
                self.status = "Test received at \(self.timeFormatter.string(from: Date()))"
            }
        }
    }

    // MARK: - Events from the relay (call on the main thread)

    func connectionUp() {
        connected = true
    }

    /// Called when the app comes to the front or leaves it.
    func appActiveChanged(_ active: Bool) {
        if active && !appActive {
            activeSince = Date()
        }
        appActive = active
    }

    /// The connection dropped and the app is reconnecting.
    func connectionDropped() {
        connected = false
        isRegistered = false
        let now = Date()
        guard appActive, now.timeIntervalSince(activeSince) > resumeGrace else {
            log?("Connection dropped while the app was in the background or just reopened; not counted", false)
            return
        }
        drops.append(now)
        drops.removeAll { now.timeIntervalSince($0) > unstableWindow }
        if drops.count > unstableDropLimit {
            raise(.unstable, "Relay connection dropped or failed to reconnect \(drops.count) times in 10 minutes")
        }
    }

    /// The user turned the relay off.
    func relayStopped() {
        connected = false
        isRegistered = false
    }

    /// The relay confirmed a registration code. `previous` is the code saved
    /// before this response, empty for a first registration or after a reset.
    func registered(code: String, previous: String) {
        isRegistered = true
        if !previous.isEmpty, previous != code {
            raise(.newCode, "The relay issued a new registration code. Open Validation Relay+ and enter the new code in OpenBubbles on each device.")
        }
        // Check in now rather than waiting up to 5 minutes for the timer.
        tick()
    }

    func validationSucceeded() {
        validationFailures = 0
        clear(.validation)
    }

    func validationFailed(_ message: String) {
        validationFailures += 1
        if validationFailures >= validationFailureLimit {
            raise(.validation, "Validation data failed \(validationFailures) times in a row: \(message)")
        }
    }

    func identifiersSucceeded() {
        clear(.identifiers)
    }

    func identifiersFailed() {
        raise(.identifiers, "Couldn't read device identifiers when OpenBubbles asked for them")
    }

    // MARK: - Internals

    private func raise(_ incident: Incident, _ reason: String) {
        if problems[incident] == nil {
            problems[incident] = (reason, Date())
            log?("Alert raised: \(reason)", true)
        }
        reportPending()
    }

    private func clear(_ incident: Incident) {
        if let problem = problems[incident] {
            log?("Alert cleared: \(problem.reason)", false)
        }
        problems.removeValue(forKey: incident)
        reported.remove(incident)
    }

    /// Sends /fail for each problem not reported yet.
    private var activeProblem: (reason: String, since: Date)? {
        problems.values.sorted(by: { $0.since < $1.since }).first
    }

    private func reportPending() {
        guard let url = baseURL else { return }
        for (incident, problem) in problems where !reported.contains(incident) {
            reported.insert(incident)
            status = "Alert sent: \(problem.reason)"
            send(url: url.appendingPathComponent("fail"), reason: problem.reason) { [weak self] error in
                guard let self, let error else { return }
                // Try again on the next tick.
                self.reported.remove(incident)
                self.status = "Couldn't send alert: \(error)"
                self.log?("Couldn't send alert: \(error)", true)
            }
        }
    }

    private func tick() {
        let now = Date()
        drops.removeAll { now.timeIntervalSince($0) > unstableWindow }
        if problems[.unstable] != nil, drops.isEmpty {
            clear(.unstable)
        }
        if let since = problems[.newCode]?.since, now.timeIntervalSince(since) > eventHold {
            clear(.newCode)
        }
        retestProblems(now)

        guard let url = baseURL else {
            status = ""
            return
        }
        reportPending()

        if let problem = activeProblem {
            // Keep the check down until this clears. Repeating the failure
            // instead of going quiet means healthchecks.io never sends a second,
            // misleading "did not arrive on time" alert; a repeat failure on a
            // check that's already down sends no email.
            send(url: url.appendingPathComponent("fail"), reason: problem.reason) { _ in }
            if !status.hasPrefix("Couldn't") {
                status = "Alert sent: \(problem.reason)"
            }
            return
        }
        guard connected, isRegistered else {
            status = "Not checking in: relay not connected"
            return
        }
        send(url: url, reason: nil) { [weak self] error in
            guard let self else { return }
            if let error {
                self.status = "Check-in failed: \(error)"
                self.log?("Check-in failed: \(error)", true)
            } else {
                self.status = "Last check-in: \(self.timeFormatter.string(from: Date()))"
            }
        }
    }

    /// Validation requests can be days apart, so an active problem is
    /// re-checked locally instead of waiting for the next real request.
    private func retestProblems(_ now: Date) {
        if problems[.identifiers] != nil, getIdentifiers() != nil {
            clear(.identifiers)
        }
        if problems[.validation] != nil,
           lastValidationRetest.map({ now.timeIntervalSince($0) >= validationRetest }) ?? true {
            lastValidationRetest = now
            generateValidationData { [weak self] result in
                DispatchQueue.main.async {
                    if case .success = result {
                        self?.validationSucceeded()
                    }
                }
            }
        }
    }

    /// Calls the URL. With a reason, it is sent as the request body, which
    /// healthchecks.io shows in the alert.
    private func send(url: URL, reason: String?, completion: @escaping (String?) -> Void) {
        var request = URLRequest(url: url, timeoutInterval: 15)
        if let reason {
            request.httpMethod = "POST"
            request.httpBody = reason.data(using: .utf8)
        }
        URLSession.shared.dataTask(with: request) { _, response, error in
            let problem: String?
            if let error {
                problem = error.localizedDescription
            } else if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                problem = "HTTP \(http.statusCode)"
            } else {
                problem = nil
            }
            DispatchQueue.main.async { completion(problem) }
        }.resume()
    }
}
