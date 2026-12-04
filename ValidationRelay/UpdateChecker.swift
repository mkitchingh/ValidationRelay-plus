//
//  UpdateChecker.swift
//  ValidationRelay
//
//  Once a day, asks GitHub for the latest published release of
//  Validation Relay+ and compares it with the installed version. Drafts and
//  pre-releases are ignored. Nothing is sent except the request itself.
//

import Foundation
import UIKit

final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    struct Release: Equatable {
        let version: String
        let notesURL: URL
        let tipaURL: URL?
    }

    /// Set when a newer release than the installed one exists.
    @Published private(set) var available: Release?
    /// Result of the last check the user started, for the settings screen.
    @Published private(set) var status: String = ""

    private let latestURL = URL(string: "https://api.github.com/repos/mkitchingh/ValidationRelay-plus/releases/latest")!
    private let checkInterval: TimeInterval = 24 * 60 * 60
    private let lastCheckKey = "updateLastCheck"
    private var timer: Timer?
    private var checking = false

    private init() {}

    var installedVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    func start() {
        guard timer == nil else { return }
        // The app runs for weeks at a time, so look hourly and check when a day has passed.
        let timer = Timer(timeInterval: 60 * 60, repeats: true) { [weak self] _ in
            self?.checkIfDue()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        check()
    }

    private func checkIfDue() {
        let last = UserDefaults.standard.double(forKey: lastCheckKey)
        if Date().timeIntervalSince1970 - last >= checkInterval {
            check()
        }
    }

    /// Checks right away and reports the result on screen.
    func checkNow(then done: (() -> Void)? = nil) {
        status = "Checking…"
        check(manual: true, then: done)
    }

    func check(manual: Bool = false, then done: (() -> Void)? = nil) {
        guard !checking else {
            if manual { status = "" }
            done?()
            return
        }
        checking = true
        var request = URLRequest(url: latestURL, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("ValidationRelay-plus/\(installedVersion)", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { [weak self] data, response, _ in
            let release = Self.parse(data: data, response: response)
            DispatchQueue.main.async {
                guard let self else { return }
                self.checking = false
                // On a network error, keep what we had and try again next hour.
                guard let release else {
                    if manual { self.status = "Couldn't reach GitHub. Try again later." }
                    done?()
                    return
                }
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: self.lastCheckKey)
                let newer = Self.isNewer(release.version, than: self.installedVersion)
                self.available = newer ? release : nil
                if manual {
                    self.status = newer ? "v\(release.version) is available" : "Up to date"
                }
                done?()
            }
        }.resume()
    }

    private static func parse(data: Data?, response: URLResponse?) -> Release? {
        guard let data,
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String,
              let html = (json["html_url"] as? String).flatMap(URL.init(string:)) else {
            return nil
        }
        let assets = json["assets"] as? [[String: Any]] ?? []
        let tipa = assets
            .first { ($0["name"] as? String)?.lowercased().hasSuffix(".tipa") == true }
            .flatMap { $0["browser_download_url"] as? String }
            .flatMap(URL.init(string:))
        let version = tag.hasPrefix("v") || tag.hasPrefix("V") ? String(tag.dropFirst()) : tag
        return Release(version: version, notesURL: html, tipaURL: tipa)
    }

    /// Compares dotted version numbers, e.g. 1.3.10 > 1.3.9.
    static func isNewer(_ a: String, than b: String) -> Bool {
        let parts = { (s: String) in s.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 } }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    // MARK: - Actions

    func openReleaseNotes() {
        guard let release = available else { return }
        UIApplication.shared.open(release.notesURL)
    }

    /// Hands the .tipa to TrollStore. Needs "URL Scheme Enabled" in TrollStore's
    /// settings. If TrollStore isn't installed, falls back to the download link.
    func installWithTrollStore() {
        guard let tipa = available?.tipaURL else {
            openReleaseNotes()
            return
        }
        var components = URLComponents()
        components.scheme = "apple-magnifier"
        components.host = "install"
        components.queryItems = [URLQueryItem(name: "url", value: tipa.absoluteString)]
        guard let url = components.url else {
            download()
            return
        }
        UIApplication.shared.open(url) { [weak self] opened in
            if !opened { self?.download() }
        }
    }

    func download() {
        guard let release = available else { return }
        UIApplication.shared.open(release.tipaURL ?? release.notesURL)
    }
}
