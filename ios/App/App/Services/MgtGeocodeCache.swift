import CoreLocation
import Foundation

/// Persistent, rate-limited reverse-geocoding cache backed by Apple's `CLGeocoder`.
/// Keys coordinates rounded to 4 decimal places (~11 m) using `en_US_POSIX` formatting
/// so Turkish locale decimal separators never corrupt cache keys.
@MainActor
final class MgtGeocodeCache {
    static let shared = MgtGeocodeCache()

    struct CachedPlace: Codable, Sendable, Equatable {
        var key: String
        var shortName: String
        var fullName: String
        var district: String
        var city: String
        var updatedAt: Double
    }

    nonisolated private static let posixLocale = Locale(identifier: "en_US_POSIX")
    private static let turkishLocale = Locale(identifier: "tr_TR")
    private static let maxEntries = 500
    private static let minSpacingSeconds: TimeInterval = 1.25
    private static let maxRequestsPerMinute = 45
    private static let negativeCooldownSeconds: TimeInterval = 5 * 60

    private let fileURL: URL
    private let geocoder = CLGeocoder()
    private var entries: [String: CachedPlace] = [:]
    private var inFlight: [String: Task<String, Never>] = [:]
    private var recentRequestDates: [Date] = []
    private var lastRequestAt: Date?
    private var negativeCooldownUntil: [String: Date] = [:]
    private var queueTail: Task<Void, Never>?

    private init() {
        let fm = FileManager.default
        let support = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        self.fileURL = support.appendingPathComponent("mgtakip_geocode_cache.json")
        load()
    }

    nonisolated static func cacheKey(lat: Double, lon: Double) -> String {
        let roundedLat = (lat * 10_000.0).rounded() / 10_000.0
        let roundedLon = (lon * 10_000.0).rounded() / 10_000.0
        return String(format: "%.4f,%.4f", locale: posixLocale, roundedLat, roundedLon)
    }

    func fallbackLabel(lat: Double, lon: Double) -> String {
        String(format: "%.4f, %.4f", locale: Self.posixLocale, lat, lon)
    }

    func cachedName(lat: Double, lon: Double) -> String? {
        guard MgtSaicClient.isValidCoordinate(lat: lat, lon: lon) else { return nil }
        let key = Self.cacheKey(lat: lat, lon: lon)
        guard let item = entries[key], !item.shortName.isEmpty else { return nil }
        return item.shortName
    }

    func cachedPlace(lat: Double, lon: Double) -> CachedPlace? {
        guard MgtSaicClient.isValidCoordinate(lat: lat, lon: lon) else { return nil }
        return entries[Self.cacheKey(lat: lat, lon: lon)]
    }

    func resolve(lat: Double, lon: Double) async -> String {
        guard MgtSaicClient.isValidCoordinate(lat: lat, lon: lon) else {
            return "—"
        }
        let key = Self.cacheKey(lat: lat, lon: lon)
        if let existing = entries[key], !existing.shortName.isEmpty {
            return existing.shortName
        }
        if let until = negativeCooldownUntil[key], until > Date() {
            return fallbackLabel(lat: lat, lon: lon)
        }
        if let activeTask = inFlight[key] {
            return await activeTask.value
        }

        let fallback = fallbackLabel(lat: lat, lon: lon)
        let previousTail = queueTail
        let task = Task<String, Never> { [weak self] in
            if let previousTail {
                await previousTail.value
            }
            guard let self else { return fallback }
            defer {
                self.inFlight.removeValue(forKey: key)
            }
            if let cached = self.entries[key], !cached.shortName.isEmpty {
                return cached.shortName
            }
            let waited = await self.waitForRateSlot()
            guard waited else {
                return fallback
            }
            if let result = await self.performReverseGeocode(key: key, lat: lat, lon: lon) {
                self.negativeCooldownUntil.removeValue(forKey: key)
                self.entries[key] = result
                self.pruneIfNeeded()
                self.save()
                return result.shortName
            } else {
                self.negativeCooldownUntil[key] = Date().addingTimeInterval(Self.negativeCooldownSeconds)
                return fallback
            }
        }
        inFlight[key] = task
        queueTail = Task<Void, Never> {
            _ = await task.value
        }
        return await task.value
    }

    func clear() {
        entries.removeAll()
        negativeCooldownUntil.removeAll()
        try? FileManager.default.removeItem(at: fileURL)
    }

    // MARK: - Rate Limiting & Geocoder

    private func waitForRateSlot() async -> Bool {
        while true {
            let now = Date()
            recentRequestDates.removeAll { now.timeIntervalSince($0) >= 60.0 }

            if recentRequestDates.count >= Self.maxRequestsPerMinute,
               let oldest = recentRequestDates.first {
                let waitSeconds = max(0.2, 60.2 - now.timeIntervalSince(oldest))
                try? await Task.sleep(nanoseconds: UInt64(waitSeconds * 1_000_000_000))
                if Task.isCancelled { return false }
                continue
            }

            if let last = lastRequestAt {
                let elapsed = now.timeIntervalSince(last)
                if elapsed < Self.minSpacingSeconds {
                    let waitSeconds = Self.minSpacingSeconds - elapsed
                    try? await Task.sleep(nanoseconds: UInt64(waitSeconds * 1_000_000_000))
                    if Task.isCancelled { return false }
                    continue
                }
            }

            let stamped = Date()
            lastRequestAt = stamped
            recentRequestDates.append(stamped)
            return true
        }
    }

    private func performReverseGeocode(key: String, lat: Double, lon: Double) async -> CachedPlace? {
        let location = CLLocation(latitude: lat, longitude: lon)
        do {
            let placemarks = try await geocoder.reverseGeocodeLocation(
                location,
                preferredLocale: Self.turkishLocale
            )
            guard let place = placemarks.first else { return nil }
            let streetParts = [place.thoroughfare, place.subThoroughfare].compactMap { $0 }.filter { !$0.isEmpty }
            let street = streetParts.joined(separator: " ")
            let neighborhood = place.subLocality ?? ""
            let district = place.subAdministrativeArea ?? place.locality ?? ""
            let city = place.administrativeArea ?? ""

            var fullParts: [String] = []
            if !street.isEmpty { fullParts.append(street) }
            if !neighborhood.isEmpty && !fullParts.contains(neighborhood) { fullParts.append(neighborhood) }
            if !district.isEmpty && !fullParts.contains(district) { fullParts.append(district) }
            if !city.isEmpty && !fullParts.contains(city) { fullParts.append(city) }

            let full = fullParts.isEmpty ? (place.name ?? "") : fullParts.joined(separator: ", ")

            var shortParts: [String] = []
            if !street.isEmpty {
                shortParts.append(street)
            } else if !neighborhood.isEmpty {
                shortParts.append(neighborhood)
            }
            if !district.isEmpty && !shortParts.contains(district) {
                shortParts.append(district)
            } else if !city.isEmpty && shortParts.isEmpty {
                shortParts.append(city)
            }
            let short = shortParts.isEmpty ? full : shortParts.joined(separator: ", ")
            guard !short.isEmpty else { return nil }

            return CachedPlace(
                key: key,
                shortName: short,
                fullName: full.isEmpty ? short : full,
                district: district,
                city: city,
                updatedAt: Date().timeIntervalSince1970 * 1000.0
            )
        } catch {
            return nil
        }
    }

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: CachedPlace].self, from: data) else {
            return
        }
        entries = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL, options: [.atomic])
        var mutableURL = fileURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableURL.setResourceValues(values)
    }

    private func pruneIfNeeded() {
        guard entries.count > Self.maxEntries else { return }
        let sortedKeys = entries.sorted { $0.value.updatedAt < $1.value.updatedAt }.map(\.key)
        let removeCount = entries.count - Self.maxEntries
        for key in sortedKeys.prefix(removeCount) {
            entries.removeValue(forKey: key)
        }
    }
}
