import EasyDockCore
import Foundation
import os

/// An archive whose list of items has been read.
struct OpenedArchive: Sendable {
    /// The part 7-Zip opens: the first of a set.
    let first: URL
    /// Every part, the only files 7-Zip may read.
    let parts: [URL]
    let format: ArchiveFormat
    let isSplit: Bool
    let info: ArchiveInfo
    let tree: ArchiveTree
    /// The code page an older Windows tool stored a ZIP's names in, when it
    /// isn't the one 7-Zip read them as.
    let nameEncoding: String.Encoding?

    /// A `.tar.gz` and its kin: listed and extracted by two runs of 7-Zip,
    /// the stream unpacked straight into tar.
    var isTarInStream: Bool { format.isStream && ExtractNaming.holdsTar(first.path) && !isSplit }
    var sevenZipType: String { format.sevenZipType + (isSplit ? ".split" : "") }

    /// Why this archive is only read; nil when items can be added to it and
    /// deleted from it.
    var editRefusal: ArchiveEditing.Refusal? {
        ArchiveEditing.refusal(format: format, isTarInStream: isTarInStream, isSplit: isSplit,
                               isEncrypted: tree.nodes[ArchiveTree.root].isEncrypted, hasOldNames: nameEncoding != nil)
    }

    func chosen(_ ids: [Int]) -> [ArchiveExtractor.Chosen] {
        tree.withoutNested(ids).map { id in
            let selector = tree.nodes[id].selector
            let written = selector.hasPrefix("./") ? String(selector.dropFirst(2)) : selector
            return ArchiveExtractor.Chosen(selector: selector, outputPath: tree.outputPath(of: id), writtenPath: written)
        }
    }
}

/// Reads what is inside an archive without extracting it: `7zz l` in its
/// sandbox, read as it prints.
enum ArchiveReader {
    enum Failure: Error, Equatable {
        case sevenZip(ExtractFailure)
        case cancelled
    }

    /// `password` is asked only when the names themselves are encrypted;
    /// nil stops.
    static func open(_ archive: URL, password: @escaping @Sendable () async -> String?) async throws(Failure) -> OpenedArchive {
        let folder = archive.deletingLastPathComponent()
        let siblings = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let volumes = ArchiveVolumes.resolve(archive.lastPathComponent, siblings: siblings)
        let first = folder.appendingPathComponent(volumes.first)
        guard FileManager.default.fileExists(atPath: first.path) else { throw .sevenZip(.missingPart(volumes.first)) }
        guard let format = ArchiveFormat.detect(ArchiveExtractor.header(of: first)) else { throw .sevenZip(.notAnArchive) }
        let parts = volumes.parts.map { folder.appendingPathComponent($0) }
        let readable = parts.map { ArchiveExtractor.realPath($0.path) }
        let path = ArchiveExtractor.realPath(first.path)
        let parser = OSAllocatedUnfairLock(initialState: ArchiveListingParser())
        let feed: @Sendable (Data) -> Void = { chunk in parser.withLock { $0.append(chunk) } }

        do {
            let status: Int32
            let errors: String
            if format.isStream, ExtractNaming.holdsTar(first.path), !volumes.isSplit {
                let pipe = Pipe()
                let stream = SevenZipProcess(arguments: SevenZip.streamArguments(type: format.sevenZipType, archive: path),
                                             readable: readable, writable: nil, standardOutput: pipe)
                let tar = SevenZipProcess(arguments: SevenZip.listTarArguments, readable: [], writable: nil, standardInput: pipe, readsClock: true)
                async let listed = tar.run(listing: feed)
                let streamed = try await stream.run()
                let list = try await listed
                (status, errors) = streamed.status == 0 ? list : (streamed.status, streamed.errors + list.errors)
            } else {
                let type = format.sevenZipType + (volumes.isSplit ? ".split" : "")
                (status, errors) = try await SevenZipProcess(arguments: SevenZip.listArguments(type: type, archive: path),
                                                             readable: readable, writable: nil, readsClock: true)
                    .run(password: password, listing: feed)
            }
            if let failure = SevenZip.failure(status: status, stderr: errors) { throw Failure.sevenZip(failure) }
        } catch {
            if let failure = error as? Failure { throw failure }
            if error is CancellationError { throw .cancelled }
            throw .sevenZip(.other(error.localizedDescription))
        }

        let listed = parser.withLock { parser -> ArchiveListingParser in
            parser.finish()
            return parser
        }
        // The same question the extractor asks of what it wrote, asked here
        // of every name in the archive.
        let encoding = format == .zip
            ? ZipNames.encoding(of: listed.entries.map { ($0.path as NSString).lastPathComponent }, preferredLanguages: Locale.preferredLanguages)
            : nil
        return OpenedArchive(first: first, parts: parts, format: format, isSplit: volumes.isSplit, info: listed.info,
                             tree: ArchiveTree(entries: listed.entries, nameEncoding: encoding), nameEncoding: encoding)
    }

    /// Reads every item against its checksum. True when all are intact,
    /// false when some are damaged.
    static func test(_ archive: OpenedArchive, progress: @escaping @Sendable (Int, String?) -> Void,
                     password: @escaping @Sendable () async -> String?) async throws(Failure) -> Bool {
        let threads = SevenZip.threads(physicalMemory: ProcessInfo.processInfo.physicalMemory, cores: ProcessInfo.processInfo.activeProcessorCount)
        let process = SevenZipProcess(arguments: SevenZip.testArguments(type: archive.sevenZipType, archive: ArchiveExtractor.realPath(archive.first.path),
                                                                        threads: threads),
                                      readable: archive.parts.map { ArchiveExtractor.realPath($0.path) }, writable: nil)
        do {
            let (status, errors) = try await process.run(progress: progress, password: password)
            switch SevenZip.failure(status: status, stderr: errors) {
            case nil: return true
            case .damaged: return false
            case let failure?: throw Failure.sevenZip(failure)
            }
        } catch {
            if let failure = error as? Failure { throw failure }
            if error is CancellationError { throw .cancelled }
            throw .sevenZip(.other(error.localizedDescription))
        }
    }
}
