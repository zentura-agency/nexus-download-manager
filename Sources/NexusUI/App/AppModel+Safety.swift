import Foundation
import NexusCore

/// Download safety in the app: warnings before risky downloads (see ``DownloadSafety``) and a
/// check of programs, installers, disk images and archives after they download.
extension AppModel {
    /// Sites the user has downloaded from before (completed downloads in the list), by
    /// registrable domain. A program from any other site asks before downloading.
    var knownDownloadSites: Set<String> {
        Set(downloads.items.filter { $0.status == .completed }
            .compactMap { ($0.finalURL ?? $0.url).host.map(DownloadSafety.registrableDomain) })
    }

    /// The pre-download check for `url` saved as `fileName` (no warnings when turned off).
    func safetyAssessment(for url: URL, fileName: String?) -> SafetyAssessment {
        guard settings.privacy.warnRiskyDownloads else { return .clear }
        return DownloadSafety.assess(url: url, fileName: fileName, knownSites: knownDownloadSites,
                                     trustedSites: Set(settings.privacy.trustedSites))
    }

    /// "Trust this site": no more warnings for its downloads.
    func trustSite(_ site: String) async {
        let domain = DownloadSafety.registrableDomain(site)
        guard !domain.isEmpty else { return }
        await updateSettings { s in
            if !s.privacy.trustedSites.contains(domain) { s.privacy.trustedSites.append(domain) }
        }
    }

    /// After a download completes: programs, installers, disk images and archives are checked.
    func checkCompletedDownload(_ item: DownloadItem) {
        guard settings.privacy.checkDownloadedPrograms, let checker = services.safetyChecker else { return }
        let kind = DownloadSafety.kind(ofFileName: item.fileName)
        guard kind == .program || kind == .archive else { return }
        let url = item.destinationURL
        let id = item.id
        let name = item.fileName
        Task { [weak self] in
            let report = await checker.check(fileAt: url, kind: kind)
            guard let self else { return }
            self.safetyReports.set(report, for: id)
            if report.isAlarming {
                self.postSafetyNotification(title: report.verdict == .infected ? "Threat found in a download" : "Check this download before opening it",
                                            body: "\(name) — \(report.summary)")
            }
        }
    }

    private func postSafetyNotification(title: String, body: String) {
        let enabled = settings.general.showNotifications
        Task { await notifications.notify(.failed, title: title, body: body, enabled: enabled) }
    }
}

/// Results of the post-download checks, kept in `SafetyReports.json` in the data folder
/// (at most 2,000, newest kept).
@MainActor @Observable
final class SafetyReportStore {
    private(set) var reports: [UUID: FileSafetyReport] = [:]
    @ObservationIgnored private let file: URL?

    init(directory: URL?) {
        file = directory?.appendingPathComponent("SafetyReports.json")
        if let file, let data = try? Data(contentsOf: file) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            reports = (try? decoder.decode([UUID: FileSafetyReport].self, from: data)) ?? [:]
        }
    }

    func report(for id: UUID) -> FileSafetyReport? { reports[id] }

    func set(_ report: FileSafetyReport, for id: UUID) {
        reports[id] = report
        if reports.count > 2000 {
            for key in reports.sorted(by: { $0.value.checkedAt < $1.value.checkedAt }).prefix(reports.count - 2000).map(\.key) {
                reports[key] = nil
            }
        }
        save()
    }

    func remove(_ id: UUID) {
        guard reports.removeValue(forKey: id) != nil else { return }
        save()
    }

    private func save() {
        guard let file else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(reports) else { return }
        try? data.write(to: file, options: [.atomic])
    }
}
