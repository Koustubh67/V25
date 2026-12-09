import Foundation
import Observation

@MainActor
@Observable
final class CareerViewModel {
    @ObservationIgnored private let session: SessionViewModel

    init(session: SessionViewModel) {
        self.session = session
    }

    var chapters: [CareerChapter] { CareerChapter.allCases }

    var unlockedLevel: Int {
        session.profile?.unlockedLevel ?? 1
    }

    func isUnlocked(_ chapter: CareerChapter) -> Bool {
        chapter.levels.lowerBound <= unlockedLevel
    }

    func levels(in chapter: CareerChapter) -> [CareerLevelStatus] {
        chapter.levels.map { level in
            CareerLevelStatus(
                level: level,
                stars: session.profile?.stars(forLevel: level) ?? 0,
                isUnlocked: level <= unlockedLevel
            )
        }
    }

    func starsText(for chapter: CareerChapter) -> String {
        let earned = levels(in: chapter).reduce(0) { $0 + $1.stars }
        return "\(earned)/\(CareerChapter.levelsPerChapter * 3)★"
    }
}
