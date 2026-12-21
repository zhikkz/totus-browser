// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

enum TotusDASHContentType: String, Equatable, Sendable {
    case video, audio, text, other
}

/// One rendition of a DASH period, with the segments that download it.
struct TotusDASHRepresentation: Equatable, Sendable {
    let id: String
    let contentType: TotusDASHContentType
    let mimeType: String?
    let codecs: String?
    /// In bits per second.
    let bandwidth: Int
    let width: Int?
    let height: Int?
    /// The `lang` of the AdaptationSet.
    let language: String?
    let playlist: TotusMediaPlaylist
}

struct TotusDASHPeriod: Equatable, Sendable {
    let id: String?
    /// In seconds from the start of the presentation.
    let start: Double
    /// In seconds; nil when the manifest does not say.
    let duration: Double?
    let representations: [TotusDASHRepresentation]
}

struct TotusDASHManifest: Equatable, Sendable {
    /// In seconds.
    let duration: Double?
    let periods: [TotusDASHPeriod]
}

/// Reads a static MPEG-DASH manifest (ISO/IEC 23009-1). Protected content is refused, never read.
enum TotusDASHManifestParser {
    /// The most segments one representation may have, so a hostile manifest cannot allocate without limit.
    static let maximumSegmentCount = 200_000
    /// The most segments of all representations together, so that many representations cannot add up without limit.
    static let maximumTotalSegmentCount = 500_000

    static func parse(
        _ data: Data,
        manifestURL: URL,
        segmentLimit: Int = TotusDASHManifestParser.maximumTotalSegmentCount
    ) throws -> TotusDASHManifest {
        let root = try parseTree(data)
        if let marker = protectionMarker(in: root) {
            throw TotusMediaError.protectedContent(marker)
        }
        guard root.attributes["type"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != "dynamic" else {
            throw TotusMediaError.unsupported("live")
        }
        let periodElements = root.elements(named: "Period")
        guard !periodElements.isEmpty else {
            throw TotusMediaError.malformed("The MPD has no Period")
        }
        let presentationDuration = try durationAttribute("mediaPresentationDuration", of: root)
        let timings = try periodTimings(periodElements, presentationDuration: presentationDuration)
        let rootBase = try resolvedBase(of: root, parent: TotusDASHBase(url: manifestURL, isExplicit: false))
        let context = TotusDASHContext(base: rootBase, template: nil, list: nil, segmentBase: nil)
        var periods: [TotusDASHPeriod] = []
        var remainingSegments = segmentLimit
        for (element, timing) in zip(periodElements, timings) {
            let period = try buildPeriod(element, timing: timing, context: context, remainingSegments: &remainingSegments)
            periods.append(period)
        }
        var duration = presentationDuration
        if duration == nil, let last = timings.last, let lastDuration = last.duration {
            duration = last.start + lastDuration
        }
        return TotusDASHManifest(duration: duration, periods: periods)
    }
}

/// Reads the `xs:duration` values of a DASH manifest, such as `PT1H2M3.5S`. Years and months have no fixed length.
enum TotusISO8601Duration {
    static func seconds(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("P") else { return nil }
        var total = 0.0
        var number = ""
        var isTimePart = false
        var lastRank = 0
        for character in trimmed.dropFirst() {
            if character == "T", !isTimePart, number.isEmpty {
                isTimePart = true
                continue
            }
            if "0123456789.".contains(character) {
                number.append(character)
                continue
            }
            guard let component = unit(for: character, isTimePart: isTimePart),
                  component.rank > lastRank,
                  let value = Double(number) else {
                return nil
            }
            total += value * component.seconds
            lastRank = component.rank
            number = ""
        }
        let hasTimeValue = lastRank > 1
        guard number.isEmpty, lastRank > 0, !isTimePart || hasTimeValue, total.isFinite else { return nil }
        return total
    }

    private static func unit(for character: Character, isTimePart: Bool) -> (seconds: Double, rank: Int)? {
        switch (character, isTimePart) {
        case ("D", false):
            return (seconds: 86_400, rank: 1)
        case ("H", true):
            return (seconds: 3_600, rank: 2)
        case ("M", true):
            return (seconds: 60, rank: 3)
        case ("S", true):
            return (seconds: 1, rank: 4)
        default:
            return nil
        }
    }
}

/// An XML element of the manifest.
private struct TotusDASHNode: Sendable {
    let name: String
    let attributes: [String: String]
    var children: [TotusDASHNode] = []
    var text = ""

    func elements(named name: String) -> [TotusDASHNode] {
        children.filter { $0.name == name }
    }

    func firstChild(named name: String) -> TotusDASHNode? {
        children.first { $0.name == name }
    }
}

/// Builds the element tree while `XMLParser.parse()` runs. It stops at once when the root is not an MPD, or at an
/// entity declaration, which a manifest never needs and which could hide elements or read a local file.
private final class TotusDASHTreeBuilder: NSObject, XMLParserDelegate {
    private(set) var rootName: String?
    private(set) var root: TotusDASHNode?
    private(set) var declaresEntities = false
    private var stack: [TotusDASHNode] = []

    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
        declaresEntities = true
        parser.abortParsing()
    }

    func parser(
        _ parser: XMLParser,
        foundExternalEntityDeclarationWithName name: String,
        publicID: String?,
        systemID: String?
    ) {
        declaresEntities = true
        parser.abortParsing()
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        if rootName == nil {
            rootName = elementName
            guard elementName == "MPD" else {
                parser.abortParsing()
                return
            }
        }
        stack.append(TotusDASHNode(name: elementName, attributes: attributeDict))
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        guard let node = stack.popLast() else { return }
        if stack.isEmpty {
            root = node
        } else {
            stack[stack.count - 1].children.append(node)
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard !stack.isEmpty else { return }
        stack[stack.count - 1].text += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        guard !stack.isEmpty else { return }
        stack[stack.count - 1].text += String(decoding: CDATABlock, as: UTF8.self)
    }
}

private struct TotusDASHBase: Sendable {
    let url: URL
    /// A BaseURL element set it, rather than the manifest's own URL.
    let isExplicit: Bool
}

/// A SegmentTemplate, a SegmentList or a SegmentBase, merged down from the Period to the Representation.
private struct TotusDASHSegmentInfo: Sendable {
    var attributes: [String: String] = [:]
    var timeline: TotusDASHNode?
    var initialization: TotusDASHNode?
    var segmentURLs: [TotusDASHNode] = []
}

/// What a Period, an AdaptationSet or a Representation inherits from the levels above it.
private struct TotusDASHContext: Sendable {
    let base: TotusDASHBase
    let template: TotusDASHSegmentInfo?
    let list: TotusDASHSegmentInfo?
    let segmentBase: TotusDASHSegmentInfo?
}

private struct TotusDASHPeriodTiming: Sendable {
    let start: Double
    let duration: Double?
}

private struct TotusDASHScope: Sendable {
    let id: String
    let bandwidth: Int
    let baseURL: URL
    let periodDuration: Double?
}

private struct TotusDASHSegmentTime: Sendable {
    /// In timescale units, for `$Time$`.
    let start: Int64
    /// In seconds.
    let duration: Double
}

private extension TotusDASHManifestParser {
    /// Bounds every integer attribute so that segment arithmetic stays far from overflowing.
    static let maximumInteger: Int64 = 1 << 53

    /// Elements that only DRM or segment encryption uses (`cenc:pssh`, `mspr:pro`, DASH-IF `Laurl`, ISO/IEC 23009-4).
    static let protectionElementNames: Set<String> = ["pssh", "pro", "laurl", "Laurl", "SegmentEncryption", "CryptoPeriod"]
    static let protectionSchemes: Set<String> = ["urn:mpeg:dash:mp4protection:2011", "urn:mpeg:dash:sea:2012"]

    static var tooManySegments: TotusMediaError {
        .malformed("A Representation has more than \(maximumSegmentCount) segments")
    }

    /// The first sign of DRM or segment encryption in `root` or anywhere below it, in document order.
    static func protectionMarker(in root: TotusDASHNode) -> String? {
        var pending = [root]
        while let node = pending.popLast() {
            if node.name == "ContentProtection" {
                return node.attributes["schemeIdUri"] ?? node.name
            }
            if protectionElementNames.contains(node.name) {
                return node.name
            }
            if node.attributes.keys.contains(where: { $0 == "default_KID" || $0.hasSuffix(":default_KID") }) {
                return "default_KID"
            }
            if let scheme = node.attributes["schemeIdUri"],
               protectionSchemes.contains(scheme.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) {
                return scheme
            }
            pending.append(contentsOf: node.children.reversed())
        }
        return nil
    }

    static func parseTree(_ data: Data) throws -> TotusDASHNode {
        let builder = TotusDASHTreeBuilder()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = builder
        let isWellFormed = parser.parse()
        guard !builder.declaresEntities else {
            throw TotusMediaError.malformed("The MPD declares entities")
        }
        guard builder.rootName == "MPD" else {
            throw TotusMediaError.notAPlaylist
        }
        guard isWellFormed, let root = builder.root else {
            throw TotusMediaError.malformed("The MPD is not well-formed XML")
        }
        return root
    }

    static func periodTimings(
        _ periods: [TotusDASHNode],
        presentationDuration: Double?
    ) throws -> [TotusDASHPeriodTiming] {
        var starts: [Double] = []
        for (index, period) in periods.enumerated() {
            if let start = try durationAttribute("start", of: period) {
                starts.append(start)
            } else if index == 0 {
                starts.append(0)
            } else if let previousDuration = try durationAttribute("duration", of: periods[index - 1]) {
                starts.append(starts[index - 1] + previousDuration)
            } else {
                throw TotusMediaError.malformed("Period \(index + 1) has no start")
            }
        }
        var timings: [TotusDASHPeriodTiming] = []
        for (index, period) in periods.enumerated() {
            var duration = try durationAttribute("duration", of: period)
            if duration == nil, index + 1 < starts.count {
                duration = starts[index + 1] - starts[index]
            } else if duration == nil, let presentationDuration {
                duration = presentationDuration - starts[index]
            }
            if let duration, duration < 0 {
                throw TotusMediaError.malformed("Period \(index + 1) ends before it starts")
            }
            timings.append(TotusDASHPeriodTiming(start: starts[index], duration: duration))
        }
        return timings
    }

    static func buildPeriod(
        _ element: TotusDASHNode,
        timing: TotusDASHPeriodTiming,
        context: TotusDASHContext,
        remainingSegments: inout Int
    ) throws -> TotusDASHPeriod {
        let periodContext = try descend(context, into: element)
        var representations: [TotusDASHRepresentation] = []
        for adaptationSet in element.elements(named: "AdaptationSet") {
            let setContext = try descend(periodContext, into: adaptationSet)
            for representationElement in adaptationSet.elements(named: "Representation") {
                let representation = try buildRepresentation(
                    representationElement,
                    in: adaptationSet,
                    context: setContext,
                    periodDuration: timing.duration
                )
                remainingSegments -= representation.playlist.segments.count
                guard remainingSegments >= 0 else {
                    throw TotusMediaError.malformed("The MPD has too many segments")
                }
                representations.append(representation)
            }
        }
        return TotusDASHPeriod(
            id: element.attributes["id"],
            start: timing.start,
            duration: timing.duration,
            representations: representations
        )
    }

    static func buildRepresentation(
        _ element: TotusDASHNode,
        in adaptationSet: TotusDASHNode,
        context: TotusDASHContext,
        periodDuration: Double?
    ) throws -> TotusDASHRepresentation {
        guard let id = element.attributes["id"], !id.isEmpty else {
            throw TotusMediaError.malformed("A Representation has no id")
        }
        guard let bandwidthText = element.attributes["bandwidth"],
              let bandwidth = Int(bandwidthText.trimmingCharacters(in: .whitespaces)),
              bandwidth >= 0 else {
            throw TotusMediaError.malformed("Representation \(id) has no bandwidth")
        }
        let mimeType = element.attributes["mimeType"] ?? adaptationSet.attributes["mimeType"]
        let codecs = element.attributes["codecs"] ?? adaptationSet.attributes["codecs"]
        let representationContext = try descend(context, into: element)
        let scope = TotusDASHScope(
            id: id,
            bandwidth: bandwidth,
            baseURL: representationContext.base.url,
            periodDuration: periodDuration
        )
        let playlist = try buildPlaylist(scope: scope, context: representationContext)
        return TotusDASHRepresentation(
            id: id,
            contentType: contentType(adaptationSet.attributes["contentType"], mimeType: mimeType, codecs: codecs),
            mimeType: mimeType,
            codecs: codecs,
            bandwidth: bandwidth,
            width: integerValue("width", of: element, inheritingFrom: adaptationSet),
            height: integerValue("height", of: element, inheritingFrom: adaptationSet),
            language: adaptationSet.attributes["lang"],
            playlist: playlist
        )
    }

    static func contentType(_ declared: String?, mimeType: String?, codecs: String?) -> TotusDASHContentType {
        if let declared,
           let declaredType = TotusDASHContentType(rawValue: declared.lowercased()),
           declaredType != .other {
            return declaredType
        }
        if let mimeType = mimeType?.lowercased() {
            if mimeType.hasPrefix("video/") { return .video }
            if mimeType.hasPrefix("audio/") { return .audio }
            if mimeType.hasPrefix("text/") || mimeType.hasPrefix("application/ttml+xml") { return .text }
        }
        if let codecs = codecs?.lowercased(), codecs.hasPrefix("stpp") || codecs.hasPrefix("wvtt") {
            return .text
        }
        return .other
    }

    static func descend(_ context: TotusDASHContext, into element: TotusDASHNode) throws -> TotusDASHContext {
        let list = element.firstChild(named: "SegmentList")
        guard !isRemote(element), !isRemote(list) else {
            throw TotusMediaError.unsupported("An XLink to remote content")
        }
        let base = try resolvedBase(of: element, parent: context.base)
        return TotusDASHContext(
            base: base,
            template: inherited(context.template, from: element.firstChild(named: "SegmentTemplate")),
            list: inherited(context.list, from: list),
            segmentBase: inherited(context.segmentBase, from: element.firstChild(named: "SegmentBase"))
        )
    }

    /// An element whose content is elsewhere, behind an `xlink:href`.
    static func isRemote(_ element: TotusDASHNode?) -> Bool {
        element?.attributes.keys.contains { $0 == "href" || $0.hasSuffix(":href") } ?? false
    }

    static func inherited(_ parent: TotusDASHSegmentInfo?, from element: TotusDASHNode?) -> TotusDASHSegmentInfo? {
        guard let element else { return parent }
        var info = parent ?? TotusDASHSegmentInfo()
        info.attributes.merge(element.attributes) { _, child in child }
        info.timeline = element.firstChild(named: "SegmentTimeline") ?? info.timeline
        info.initialization = element.firstChild(named: "Initialization") ?? info.initialization
        let segmentURLs = element.elements(named: "SegmentURL")
        if !segmentURLs.isEmpty {
            info.segmentURLs = segmentURLs
        }
        return info
    }

    static func resolvedBase(of element: TotusDASHNode, parent: TotusDASHBase) throws -> TotusDASHBase {
        guard let baseElement = element.firstChild(named: "BaseURL") else { return parent }
        let text = baseElement.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return parent }
        let url = try resolve(text, against: parent.url)
        return TotusDASHBase(url: url, isExplicit: true)
    }

    static func buildPlaylist(scope: TotusDASHScope, context: TotusDASHContext) throws -> TotusMediaPlaylist {
        let segments: [TotusMediaSegment]
        if let template = context.template {
            segments = try templateSegments(template, scope: scope)
        } else if let list = context.list {
            segments = try listSegments(list, scope: scope)
        } else if context.base.isExplicit, !scope.baseURL.hasDirectoryPath {
            let initialization = try separateInitialization(of: context.segmentBase, mediaURL: scope.baseURL)
            let segment = TotusMediaSegment(
                resource: TotusMediaResource(url: scope.baseURL),
                duration: scope.periodDuration ?? 0,
                sequence: 0,
                initialization: initialization
            )
            segments = [segment]
        } else {
            throw TotusMediaError.malformed("Representation \(scope.id) has neither segments nor a media file BaseURL")
        }
        return TotusMediaPlaylist(segments: segments, isComplete: true)
    }

    /// The Initialization of a SegmentBase when it is in another file. Otherwise the media file already starts with it.
    static func separateInitialization(of info: TotusDASHSegmentInfo?, mediaURL: URL) throws -> TotusMediaResource? {
        guard let resource = try initializationResource(info?.initialization, baseURL: mediaURL),
              resource.url.absoluteString != mediaURL.absoluteString else {
            return nil
        }
        return resource
    }
}

private extension TotusDASHManifestParser {
    static func templateSegments(
        _ template: TotusDASHSegmentInfo,
        scope: TotusDASHScope
    ) throws -> [TotusMediaSegment] {
        guard let media = template.attributes["media"] else {
            throw TotusMediaError.malformed("The SegmentTemplate of \(scope.id) has no media")
        }
        let startNumber = try parseInteger(template.attributes["startNumber"]) ?? 1
        let timescale = try timescaleAttribute(of: template)
        let initialization = try templateInitialization(template, scope: scope)
        let times: [TotusDASHSegmentTime]
        if let timeline = template.timeline {
            let end = try periodEnd(of: template, timescale: timescale, periodDuration: scope.periodDuration)
            times = try timelineTimes(timeline, timescale: timescale, end: end)
        } else {
            times = try fixedTimes(of: template, timescale: timescale, periodDuration: scope.periodDuration)
        }
        var segments: [TotusMediaSegment] = []
        segments.reserveCapacity(times.count)
        for (index, time) in times.enumerated() {
            let number = Int(startNumber) + index
            let path = try expand(media, scope: scope, number: number, time: time.start)
            let url = try resolve(path, against: scope.baseURL)
            let segment = TotusMediaSegment(
                resource: TotusMediaResource(url: url),
                duration: time.duration,
                sequence: number,
                initialization: initialization
            )
            segments.append(segment)
        }
        return segments
    }

    static func templateInitialization(
        _ template: TotusDASHSegmentInfo,
        scope: TotusDASHScope
    ) throws -> TotusMediaResource? {
        guard let pattern = template.attributes["initialization"] else {
            return try initializationResource(template.initialization, baseURL: scope.baseURL)
        }
        let path = try expand(pattern, scope: scope, number: nil, time: nil)
        let url = try resolve(path, against: scope.baseURL)
        return TotusMediaResource(url: url)
    }

    static func timelineTimes(
        _ timeline: TotusDASHNode,
        timescale: Int64,
        end: Int64?
    ) throws -> [TotusDASHSegmentTime] {
        let entries = timeline.elements(named: "S")
        var times: [TotusDASHSegmentTime] = []
        var start: Int64 = 0
        for (index, entry) in entries.enumerated() {
            guard let duration = try parseInteger(entry.attributes["d"]), duration > 0 else {
                throw TotusMediaError.malformed("A SegmentTimeline S element has no duration")
            }
            if let explicitStart = try parseInteger(entry.attributes["t"]) {
                start = explicitStart
            }
            var repeatEnd = end
            if index + 1 < entries.count, let nextStart = try parseInteger(entries[index + 1].attributes["t"]) {
                repeatEnd = nextStart
            }
            let count = try segmentCount(of: entry, start: start, duration: duration, end: repeatEnd)
            guard count <= maximumSegmentCount - times.count else { throw tooManySegments }
            let seconds = Double(duration) / Double(timescale)
            for _ in 0..<count {
                times.append(TotusDASHSegmentTime(start: start, duration: seconds))
                start = try checkedSum(start, duration)
            }
        }
        return times
    }

    /// How many segments one S element stands for. `r="-1"` repeats it until `end`.
    static func segmentCount(of entry: TotusDASHNode, start: Int64, duration: Int64, end: Int64?) throws -> Int {
        var repeatCount = 0
        if let text = entry.attributes["r"] {
            guard let value = Int(text.trimmingCharacters(in: .whitespaces)) else {
                throw TotusMediaError.malformed("Not a valid repeat count: \(text)")
            }
            repeatCount = value
        }
        if repeatCount >= 0 {
            guard repeatCount < maximumSegmentCount else { throw tooManySegments }
            return repeatCount + 1
        }
        guard let end else {
            throw TotusMediaError.malformed("A SegmentTimeline repeats until a period end that is unknown")
        }
        guard end > start else { return 0 }
        let span = end - start
        let count = span / duration + (span % duration == 0 ? 0 : 1)
        guard count <= Int64(maximumSegmentCount) else { throw tooManySegments }
        return Int(count)
    }

    static func fixedTimes(
        of template: TotusDASHSegmentInfo,
        timescale: Int64,
        periodDuration: Double?
    ) throws -> [TotusDASHSegmentTime] {
        guard let duration = try parseInteger(template.attributes["duration"]), duration > 0 else {
            throw TotusMediaError.malformed("A SegmentTemplate has neither a duration nor a SegmentTimeline")
        }
        guard let periodDuration else {
            throw TotusMediaError.malformed("A SegmentTemplate without a SegmentTimeline needs the period duration")
        }
        let segmentSeconds = Double(duration) / Double(timescale)
        let exactCount = periodDuration / segmentSeconds
        let nearestCount = exactCount.rounded()
        let count = abs(exactCount - nearestCount) < 0.000_001 ? nearestCount : exactCount.rounded(.up)
        guard count.isFinite, count >= 0, count <= Double(maximumSegmentCount) else { throw tooManySegments }
        var times: [TotusDASHSegmentTime] = []
        var start: Int64 = 0
        for index in 0..<Int(count) {
            let remaining = periodDuration - Double(index) * segmentSeconds
            times.append(TotusDASHSegmentTime(start: start, duration: min(segmentSeconds, remaining)))
            start = try checkedSum(start, duration)
        }
        return times
    }

    /// The end of the period on the media timeline, in timescale units.
    static func periodEnd(of info: TotusDASHSegmentInfo, timescale: Int64, periodDuration: Double?) throws -> Int64? {
        guard let periodDuration else { return nil }
        let units = (periodDuration * Double(timescale)).rounded()
        guard units.isFinite, units >= 0, units <= Double(maximumInteger) else {
            throw TotusMediaError.malformed("The period is too long")
        }
        let offset = try parseInteger(info.attributes["presentationTimeOffset"]) ?? 0
        return try checkedSum(offset, Int64(units))
    }

    static func timescaleAttribute(of info: TotusDASHSegmentInfo) throws -> Int64 {
        let timescale = try parseInteger(info.attributes["timescale"]) ?? 1
        guard timescale > 0 else {
            throw TotusMediaError.malformed("A timescale of 0")
        }
        return timescale
    }

    static func listSegments(_ list: TotusDASHSegmentInfo, scope: TotusDASHScope) throws -> [TotusMediaSegment] {
        let segmentURLs = list.segmentURLs
        guard segmentURLs.count <= maximumSegmentCount else { throw tooManySegments }
        let startNumber = try parseInteger(list.attributes["startNumber"]) ?? 1
        let initialization = try initializationResource(list.initialization, baseURL: scope.baseURL)
        let durations = try listDurations(list, count: segmentURLs.count, scope: scope)
        var segments: [TotusMediaSegment] = []
        for (index, segmentURL) in segmentURLs.enumerated() {
            let resource = try mediaResource(
                path: segmentURL.attributes["media"],
                range: segmentURL.attributes["mediaRange"],
                baseURL: scope.baseURL
            )
            let segment = TotusMediaSegment(
                resource: resource,
                duration: durations[index],
                sequence: Int(startNumber) + index,
                initialization: initialization
            )
            segments.append(segment)
        }
        return segments
    }

    static func listDurations(_ list: TotusDASHSegmentInfo, count: Int, scope: TotusDASHScope) throws -> [Double] {
        let timescale = try timescaleAttribute(of: list)
        if let timeline = list.timeline {
            let end = try periodEnd(of: list, timescale: timescale, periodDuration: scope.periodDuration)
            let times = try timelineTimes(timeline, timescale: timescale, end: end)
            guard times.count >= count else {
                throw TotusMediaError.malformed("The SegmentTimeline of \(scope.id) is shorter than its SegmentList")
            }
            return times.prefix(count).map { $0.duration }
        }
        if let duration = try parseInteger(list.attributes["duration"]) {
            return Array(repeating: Double(duration) / Double(timescale), count: count)
        }
        let share = count > 0 ? (scope.periodDuration ?? 0) / Double(count) : 0
        return Array(repeating: share, count: count)
    }
}

private extension TotusDASHManifestParser {
    /// Fills in the `$RepresentationID$`, `$Number$`, `$Bandwidth$`, `$Time$` and `$$` identifiers of a template.
    static func expand(_ template: String, scope: TotusDASHScope, number: Int?, time: Int64?) throws -> String {
        var result = ""
        var rest = Substring(template)
        while let open = rest.firstIndex(of: "$") {
            result.append(contentsOf: rest[..<open])
            let identifierStart = rest.index(after: open)
            guard let close = rest[identifierStart...].firstIndex(of: "$") else {
                throw TotusMediaError.malformed("Unclosed identifier in the template \(template)")
            }
            let value = try substitution(for: rest[identifierStart..<close], scope: scope, number: number, time: time)
            result.append(value)
            rest = rest[rest.index(after: close)...]
        }
        result.append(contentsOf: rest)
        return result
    }

    static func substitution(
        for identifier: Substring,
        scope: TotusDASHScope,
        number: Int?,
        time: Int64?
    ) throws -> String {
        guard !identifier.isEmpty else { return "$" }
        let name: String
        let format: Substring?
        if let percent = identifier.firstIndex(of: "%") {
            name = String(identifier[..<percent])
            format = identifier[identifier.index(after: percent)...]
        } else {
            name = String(identifier)
            format = nil
        }
        let value: Int64?
        switch name {
        case "RepresentationID":
            guard format == nil else {
                throw TotusMediaError.malformed("$RepresentationID$ cannot have a format")
            }
            return scope.id
        case "Number":
            value = number.map { Int64($0) }
        case "Bandwidth":
            value = Int64(scope.bandwidth)
        case "Time":
            value = time
        default:
            value = nil
        }
        guard let value else {
            throw TotusMediaError.malformed("The template identifier $\(identifier)$ cannot be used here")
        }
        return try padded(value, format: format)
    }

    /// Writes `value` with a printf width tag such as `%05d`, zero-padded as DASH requires.
    static func padded(_ value: Int64, format: Substring?) throws -> String {
        let digits = String(value)
        guard let format else { return digits }
        let widthText = format.dropLast()
        let width = widthText.isEmpty ? 0 : (Int(widthText) ?? -1)
        guard format.hasSuffix("d"), width >= 0, width <= 32 else {
            throw TotusMediaError.malformed("Not a valid template format: %\(format)")
        }
        guard digits.count < width else { return digits }
        return String(repeating: "0", count: width - digits.count) + digits
    }

    static func initializationResource(_ element: TotusDASHNode?, baseURL: URL) throws -> TotusMediaResource? {
        guard let element else { return nil }
        return try mediaResource(path: element.attributes["sourceURL"], range: element.attributes["range"], baseURL: baseURL)
    }

    static func mediaResource(path: String?, range: String?, baseURL: URL) throws -> TotusMediaResource {
        var url = baseURL
        if let path {
            url = try resolve(path, against: baseURL)
        } else if !TotusMediaURL.isFetchable(baseURL) {
            throw TotusMediaError.unsupported("A URL that is not http or https: \(baseURL.absoluteString)")
        }
        var byteRange: TotusByteRange?
        if let range {
            byteRange = try parseByteRange(range)
        }
        return TotusMediaResource(url: url, byteRange: byteRange)
    }

    static func parseByteRange(_ text: String) throws -> TotusByteRange {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let first = Int64(parts[0]),
              let last = Int64(parts[1]),
              first >= 0,
              last >= first,
              last < Int64.max else {
            throw TotusMediaError.malformed("Not a valid byte range: \(text)")
        }
        return TotusByteRange(offset: first, length: last - first + 1)
    }

    static func resolve(_ reference: String, against base: URL) throws -> URL {
        guard let url = URL(string: reference, relativeTo: base)?.absoluteURL else {
            throw TotusMediaError.malformed("Not a valid URL: \(reference)")
        }
        guard TotusMediaURL.isFetchable(url) else {
            throw TotusMediaError.unsupported("A URL that is not http or https: \(reference)")
        }
        return url
    }

    /// A non-negative integer attribute; nil when absent.
    static func parseInteger(_ text: String?) throws -> Int64? {
        guard let text else { return nil }
        guard let value = Int64(text.trimmingCharacters(in: .whitespaces)), value >= 0, value <= maximumInteger else {
            throw TotusMediaError.malformed("Not a valid number: \(text)")
        }
        return value
    }

    static func durationAttribute(_ name: String, of element: TotusDASHNode) throws -> Double? {
        guard let text = element.attributes[name] else { return nil }
        guard let seconds = TotusISO8601Duration.seconds(text), seconds <= Double(maximumInteger) else {
            throw TotusMediaError.malformed("Not a valid duration: \(text)")
        }
        return seconds
    }

    static func integerValue(_ name: String, of element: TotusDASHNode, inheritingFrom parent: TotusDASHNode) -> Int? {
        guard let text = element.attributes[name] ?? parent.attributes[name] else { return nil }
        return Int(text.trimmingCharacters(in: .whitespaces))
    }

    static func checkedSum(_ lhs: Int64, _ rhs: Int64) throws -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        guard !overflow else {
            throw TotusMediaError.malformed("A segment time is too large")
        }
        return sum
    }
}
