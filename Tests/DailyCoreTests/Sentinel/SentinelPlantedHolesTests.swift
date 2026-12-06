import XCTest

@testable import DailyCore

/// Planted-hole evals for the Sentinel detector catalog (docs/SENTINEL.md). Each catalog id has a snapshot with a
/// planted hole and a clean decoy. The detectors must find every planted hole with its detector id and evidence, and
/// nothing in decoys, in a clean day or in sources that were not read. Recall and precision are printed per detector.
/// Written spec-first: these fail until the detectors land in `SentinelDetectors.all`.
final class SentinelPlantedHolesTests: XCTestCase {
    private struct Score {
        var planted = 0
        var found = 0
        var candidates = 0
        var falsePositives = 0

        var recall: String { "\(found)/\(planted)" }
        var precision: String { "\(candidates - falsePositives)/\(candidates)" }
        var isPerfect: Bool { found == planted && falsePositives == 0 }
    }

    private func candidates(_ snapshot: SentinelSnapshot) -> [SentinelCandidate] {
        SentinelDetectors.candidates(in: snapshot, tuning: SentinelTuning())
    }

    func testEveryCatalogIdHasAPlantedHoleAndADecoy() {
        let cases = PlantedHoles.all
        for id in PlantedHoles.catalog {
            XCTAssertTrue(cases.contains { $0.detector == id && $0.kind == .planted }, "\(id): no planted hole")
            XCTAssertTrue(cases.contains { $0.detector == id && $0.kind == .decoy }, "\(id): no decoy")
        }
        XCTAssertEqual(Set(cases.map(\.detector)), Set(PlantedHoles.catalog))
        for item in cases where item.kind == .planted {
            XCTAssertFalse(item.holes.isEmpty, "\(item.detector) \(item.name): planted case plants nothing")
        }
    }

    func testEveryCatalogDetectorIsRegistered() {
        let registered = SentinelDetectors.all.map(\.id)
        XCTAssertEqual(registered.count, Set(registered).count, "duplicate detector ids: \(registered)")
        for id in PlantedHoles.catalog {
            XCTAssertTrue(registered.contains(id), "\(id) is not registered in SentinelDetectors.all")
        }
    }

    func testDetectorsFindEveryPlantedHoleAndNothingElse() {
        var scores = Dictionary(uniqueKeysWithValues: PlantedHoles.catalog.map { ($0, Score()) })
        var failures: [String] = []
        for item in PlantedHoles.all {
            evaluate(item, scores: &scores, failures: &failures)
        }
        report(scores)
        for (id, score) in scores.sorted(by: { $0.key < $1.key }) where !score.isPerfect {
            XCTFail("\(id): recall \(score.recall), precision \(score.precision)")
        }
        for failure in failures { XCTFail(failure) }
    }

    func testACleanDayProducesNothing() {
        let found = candidates(PlantedHoles.cleanDay)
        XCTAssertEqual(found.map(\.detector), [], found.map { describe(Set($0.evidence)) }.joined(separator: "; "))
    }

    func testSourcesThatWereNotReadProduceNothing() {
        for item in PlantedHoles.all where item.kind == .planted {
            var unread = item.snapshot
            unread.sources = unread.sources.mapValues { _ in .unavailable("not read in this eval") }
            XCTAssertEqual(candidates(unread).map(\.detector), [], "\(item.detector): unavailable source found holes")
            unread.sources = [:]
            XCTAssertEqual(candidates(unread).map(\.detector), [], "\(item.detector): unread source produced findings")
        }
    }

    func testEveryCandidateCitesARecordAndKeepsItsDetectorsAreas() {
        let areas = Dictionary(uniqueKeysWithValues: SentinelDetectors.all.map { ($0.id, $0.areas) })
        for item in PlantedHoles.all {
            for candidate in candidates(item.snapshot) {
                XCTAssertTrue(candidate.isCited, "\(candidate.detector) cites nothing")
                XCTAssertTrue(
                    areas[candidate.detector]?.contains(candidate.area) == true,
                    "\(candidate.detector) reports an area it does not read")
                XCTAssertFalse(candidate.title.isEmpty, "\(candidate.detector) has no title")
            }
        }
    }

    /// Scores one case: each planted hole is found when a candidate of its detector cites all of its evidence; any
    /// other candidate is a false positive.
    private func evaluate(_ item: PlantedHoleCase, scores: inout [String: Score], failures: inout [String]) {
        let found = candidates(item.snapshot)
        for hole in item.holes {
            scores[item.detector, default: Score()].planted += 1
            if found.contains(where: { $0.detector == item.detector && hole.isSubset(of: Set($0.evidence)) }) {
                scores[item.detector, default: Score()].found += 1
            } else {
                failures.append("\(item.detector) missed in \"\(item.name)\": expected \(describe(hole))")
            }
        }
        for candidate in found {
            scores[candidate.detector, default: Score()].candidates += 1
            let cited = Set(candidate.evidence)
            let planted = candidate.detector == item.detector ? item.holes : []
            if !planted.contains(where: { $0.isSubset(of: cited) }) {
                scores[candidate.detector, default: Score()].falsePositives += 1
                let place = "\(item.kind.rawValue) \(item.detector) \"\(item.name)\""
                failures.append("\(candidate.detector) false positive in \(place): \(describe(cited))")
            }
        }
    }

    private func describe(_ evidence: Set<SentinelEvidence>) -> String {
        evidence.map { "\($0.kind.rawValue):\($0.id)" }.sorted().joined(separator: ", ")
    }

    private func report(_ scores: [String: Score]) {
        var lines = ["Sentinel planted holes: detector, recall, precision"]
        for id in PlantedHoles.catalog + scores.keys.filter({ !PlantedHoles.catalog.contains($0) }).sorted() {
            let score = scores[id] ?? Score()
            lines.append("  \(id)  recall \(score.recall)  precision \(score.precision)")
        }
        print(lines.joined(separator: "\n"))
    }
}
