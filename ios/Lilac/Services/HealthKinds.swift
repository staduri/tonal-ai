import HealthKit
import LilacCore

extension HKWorkoutActivityType {
    /// The planned kind this counts as. Sports Lilac has no kind for keep their name, so they match an activity of that name.
    var lilacKind: (kind: ActivityKind, name: String?)? {
        switch self {
        case .traditionalStrengthTraining, .functionalStrengthTraining, .coreTraining: (.strength, nil)
        case .walking: (.walk, nil)
        case .running: (.run, nil)
        case .cycling: (.bike, nil)
        case .swimming: (.swim, nil)
        case .hiking: (.hike, nil)
        case .rowing: (.row, nil)
        case .elliptical: (.elliptical, nil)
        case .stairClimbing, .stairs, .stepTraining: (.stairs, nil)
        case .highIntensityIntervalTraining: (.hiit, nil)
        case .cardioDance, .socialDance: (.dance, nil)
        case .yoga: (.yoga, nil)
        case .pilates: (.pilates, nil)
        case .flexibility: (.stretch, nil)
        case .tennis: (.other, "Tennis")
        case .pickleball: (.other, "Pickleball")
        case .badminton: (.other, "Badminton")
        case .squash: (.other, "Squash")
        case .golf: (.other, "Golf")
        case .soccer: (.other, "Soccer")
        case .basketball: (.other, "Basketball")
        case .cricket: (.other, "Cricket")
        case .volleyball: (.other, "Volleyball")
        case .boxing: (.other, "Boxing")
        case .kickboxing: (.other, "Kickboxing")
        case .martialArts: (.other, "Martial arts")
        case .climbing: (.other, "Climbing")
        case .barre: (.other, "Barre")
        case .taiChi: (.other, "Tai chi")
        case .jumpRope: (.other, "Jump rope")
        case .downhillSkiing, .crossCountrySkiing: (.other, "Skiing")
        case .snowboarding: (.other, "Snowboarding")
        case .paddleSports: (.other, "Paddling")
        default: nil
        }
    }
}

extension ActivityKind {
    /// Where Apple Health keeps the distance for this kind, when it has one worth showing.
    var distanceType: HKQuantityTypeIdentifier? {
        switch self {
        case .strength, .walk, .run, .hike: .distanceWalkingRunning
        case .bike: .distanceCycling
        case .swim: .distanceSwimming
        default: nil
        }
    }
}
