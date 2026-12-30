import Foundation

/// Finds the demonstration video for an exercise name.
///
/// The app bundles an original animated demonstration (MP4, in
/// Resources/ExerciseVideos) for every exercise in `CoachExerciseLibrary`,
/// plus a few camera-coach movements. Files are named by `slug(_:)`, e.g.
/// "Dumbbell Biceps Curl" → `dumbbell-biceps-curl.mp4`. To use your own
/// filmed video instead, add an MP4 with the same file name.
///
/// AI-generated plans use free-form names ("Seated DB Shoulder Press",
/// "Barbell Back Squat"), so names that aren't an exact match are mapped to
/// the closest demonstration by keywords. Exercises with no comparable
/// demonstration return nil rather than a misleading video.
nonisolated enum ExerciseVideoLibrary {

    struct Match: Equatable {
        /// File name without extension.
        let slug: String
        /// The exercise the video shows (differs from the request for close matches).
        let title: String
        /// True when the video shows a similar exercise rather than this exact one.
        let isClosestMatch: Bool
    }

    /// Every bundled demonstration, by slug → display title.
    static let titles: [String: String] = {
        let names = [
            "Push-ups", "Incline Push-ups", "Knee Push-ups", "Decline Push-ups",
            "Dumbbell Bench Press", "Dumbbell Floor Press", "Barbell Bench Press", "Chest Press Machine",
            "Resistance Band Chest Press", "Pike Push-ups", "Dumbbell Shoulder Press", "Overhead Press",
            "Band Overhead Press", "Bodyweight Squats", "Reverse Lunges", "Goblet Squats", "Dumbbell Lunges",
            "Barbell Squats", "Leg Press", "Band Squats", "Glute Bridges", "Single-leg Glute Bridges",
            "Dumbbell Romanian Deadlift", "Barbell Romanian Deadlift", "Band Good Mornings", "Inverted Rows",
            "One-arm Dumbbell Row", "Seated Cable Row", "Band Rows", "Pull-ups", "Assisted Pull-ups",
            "Lat Pulldown", "Band Lat Pulldown", "Dumbbell Biceps Curl", "Cable Biceps Curl", "Band Biceps Curl",
            "Close-grip Push-ups", "Dumbbell Triceps Extension", "Cable Triceps Pushdown", "Band Triceps Pushdown",
            "Plank", "Dead Bug", "Side Plank", "Cable Crunch",
            "Hammer Curl", "Front Raise", "Calf Raise", "Seated Leg Extension",
            "Lateral Raise", "Dumbbell Fly", "Bench Dips", "Lying Leg Curl", "Crunch", "Lying Leg Raise",
            "Mountain Climbers", "Step-ups", "Dumbbell Shrug", "Face Pull", "Brisk Walk", "Cat-Cow Mobility",
            "Standing Hamstring Stretch"
        ]
        return Dictionary(uniqueKeysWithValues: names.map { (slug($0), $0) })
    }()

    static func slug(_ name: String) -> String {
        name.lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    static func match(for name: String) -> Match? {
        let exact = slug(name)
        if let title = titles[exact] {
            return Match(slug: exact, title: title, isClosestMatch: false)
        }
        // Plural/singular differences ("Push-up" vs "Push-ups").
        for candidate in [exact + "s", String(exact.dropLast())] where exact.count > 3 {
            if let title = titles[candidate] { return Match(slug: candidate, title: title, isClosestMatch: false) }
        }
        guard let keyword = keywordSlug(for: name), let title = titles[keyword] else { return nil }
        return Match(slug: keyword, title: title, isClosestMatch: true)
    }

    /// Ordered keyword rules: specific variations first, general patterns last.
    static func keywordSlug(for name: String) -> String? {
        let n = " " + name.lowercased()
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ") + " "
        func has(_ words: String...) -> Bool { words.allSatisfy { n.contains($0) } }
        func any(_ words: String...) -> Bool { words.contains { n.contains($0) } }
        let band = any("band", "resistance")
        let barbell = any("barbell", " bb ", "back squat", "front squat")
        let cable = any("cable", "rope")
        let machine = has("machine")

        // Specific movements that share words with broader rules below
        if any("leg curl", "hamstring curl") { return "lying-leg-curl" }
        if any("face pull", "rear delt", "reverse fly", "reverse flye") { return "face-pull" }
        if any("lateral raise", "side raise", "lateral raises", "lat raise") { return "lateral-raise" }
        if any(" fly", " flye", "pec deck", "chest fly") { return "dumbbell-fly" }
        if any(" dip ", " dips ", "bench dip", "chair dip") { return "bench-dips" }
        if has("shrug") || has("upright row") { return "dumbbell-shrug" }
        if any("mountain climber", "burpee") { return "mountain-climbers" }
        if any("step up", "stepup", "box step") { return "step-ups" }
        if any("leg raise", "knee raise", "knee tuck", "flutter kick") { return "lying-leg-raise" }
        // Arms
        if has("hammer") && has("curl") { return "hammer-curl" }
        if has("curl") && !any("leg curl", "hamstring curl") {
            return cable ? "cable-biceps-curl" : band ? "band-biceps-curl" : "dumbbell-biceps-curl"
        }
        if any("pushdown", "push down", "pressdown") { return band ? "band-triceps-pushdown" : "cable-triceps-pushdown" }
        if any("tricep extension", "triceps extension", "overhead extension", "skull crusher", "skullcrusher") {
            return cable ? "cable-triceps-pushdown" : "dumbbell-triceps-extension"
        }
        // Push-ups
        let pushUp = any("push up", "pushup", "press up")
        if pushUp && any("close", "diamond", "narrow", "triceps") { return "close-grip-push-ups" }
        if has("pike") { return "pike-push-ups" }
        if pushUp && has("incline") { return "incline-push-ups" }
        if pushUp && has("decline") { return "decline-push-ups" }
        if pushUp && has("knee") { return "knee-push-ups" }
        if pushUp { return "push-ups" }
        // Chest presses
        if has("floor press") { return "dumbbell-floor-press" }
        if has("press") && any("incline", "decline") && !pushUp { return barbell ? "barbell-bench-press" : "dumbbell-bench-press" }
        if has("bench") && has("press") { return barbell ? "barbell-bench-press" : "dumbbell-bench-press" }
        if has("chest press") {
            return band ? "resistance-band-chest-press" : machine ? "chest-press-machine" : "dumbbell-bench-press"
        }
        // Shoulders
        if any("shoulder press", "overhead press", "military press", "arnold press", " ohp ") {
            return band ? "band-overhead-press" : barbell || has("military") ? "overhead-press" : "dumbbell-shoulder-press"
        }
        if has("front raise") { return "front-raise" }
        // Legs
        if has("calf") { return "calf-raise" }
        if has("leg extension") || has("knee extension") { return "seated-leg-extension" }
        if has("leg press") { return "leg-press" }
        if has("goblet") { return "goblet-squats" }
        if any("lunge", "split squat") {
            return any("dumbbell", " db ", "weighted") ? "dumbbell-lunges" : "reverse-lunges"
        }
        if has("squat") { return barbell ? "barbell-squats" : band ? "band-squats" : "bodyweight-squats" }
        if any("bridge", "hip thrust") { return any("single", "one leg", "one-leg") ? "single-leg-glute-bridges" : "glute-bridges" }
        if has("good morning") { return "band-good-mornings" }
        if any("romanian", " rdl", "deadlift", "stiff leg") {
            return barbell ? "barbell-romanian-deadlift" : band ? "band-good-mornings" : "dumbbell-romanian-deadlift"
        }
        // Back
        if any("inverted row", "australian") { return "inverted-rows" }
        if any("pull up", "pullup", "chin up", "chinup") { return any("assist", "band") ? "assisted-pull-ups" : "pull-ups" }
        if has("pulldown") || has("pull down") { return band ? "band-lat-pulldown" : "lat-pulldown" }
        if has("row") && !has("upright") {
            if cable || has("seated") { return "seated-cable-row" }
            if band { return "band-rows" }
            return "one-arm-dumbbell-row"
        }
        // Core
        if has("side plank") { return "side-plank" }
        if has("plank") { return "plank" }
        if has("dead bug") { return "dead-bug" }
        if has("crunch") && cable { return "cable-crunch" }
        if any("crunch", "sit up", "situp", "russian twist", "v up", "toe touch") { return "crunch" }
        // Active recovery
        if any("cat cow", "mobility", "yoga", "foam roll") { return "cat-cow-mobility" }
        if any("stretch", "cool down", "cooldown", "flexibility") { return "standing-hamstring-stretch" }
        if any("walk", "jog", " run", "cycle", "cycling", " bike", "cardio", "treadmill", "elliptical",
               "march", "jumping jack", "high knees", "jump rope", "skipping") { return "brisk-walk" }
        // Last resort: a demonstration for the same muscle group.
        if any("chest", "pec") { return "push-ups" }
        if any("shoulder", "delt") { return "dumbbell-shoulder-press" }
        if any("hamstring") { return "dumbbell-romanian-deadlift" }
        if any("glute", "hip thrust", "kettlebell swing") { return "glute-bridges" }
        if any("quad", " leg ", "legs") { return "bodyweight-squats" }
        if any("lat ", "back ") { return "one-arm-dumbbell-row" }
        if any("bicep") { return "dumbbell-biceps-curl" }
        if any("tricep") { return "dumbbell-triceps-extension" }
        if any(" abs", "core", "oblique") { return "plank" }
        return nil
    }
}

/// Exercise-specific technique cues shown under the demonstration.
nonisolated enum ExerciseTechniqueTips {
    /// Three short cues per exercise. Each is a key in Localizable.xcstrings.
    static func tips(for slug: String) -> [String] {
        switch slug {
        case "push-ups", "incline-push-ups", "knee-push-ups", "decline-push-ups":
            return ["Hands just wider than shoulders", "Body in one straight line", "Chest down, elbows at 45°"]
        case "close-grip-push-ups":
            return ["Hands under your shoulders", "Elbows brush your sides", "Keep your body rigid"]
        case "pike-push-ups":
            return ["Hips high, body in a V", "Lower your head toward the floor", "Press up through your shoulders"]
        case "dumbbell-bench-press", "barbell-bench-press", "dumbbell-floor-press":
            return ["Feet flat, shoulder blades back", "Lower to mid-chest, elbows at 45°", "Press up without bouncing"]
        case "chest-press-machine", "resistance-band-chest-press":
            return ["Handles at mid-chest", "Press until arms are straight", "Return slowly"]
        case "dumbbell-shoulder-press", "overhead-press", "band-overhead-press":
            return ["Start at shoulder height", "Press straight up", "Brace your core, don't lean back"]
        case "bodyweight-squats", "goblet-squats", "barbell-squats", "band-squats":
            return ["Feet shoulder-width apart", "Hips back, knees over toes", "Chest up, heels down"]
        case "reverse-lunges", "dumbbell-lunges":
            return ["Step back to 90° knees", "Keep your torso tall", "Push through the front heel"]
        case "leg-press":
            return ["Back flat against the pad", "Lower to 90° knees", "Don't lock your knees"]
        case "glute-bridges", "single-leg-glute-bridges":
            return ["Feet close to your hips", "Lift until knees, hips and shoulders line up", "Squeeze your glutes at the top"]
        case "dumbbell-romanian-deadlift", "barbell-romanian-deadlift", "band-good-mornings":
            return ["Soft knees, hips back", "Flat back, weight close", "Stand tall by driving hips forward"]
        case "inverted-rows", "one-arm-dumbbell-row", "seated-cable-row", "band-rows":
            return ["Flat back, shoulders down", "Pull elbows toward your hips", "Lower to straight arms"]
        case "pull-ups", "assisted-pull-ups", "lat-pulldown", "band-lat-pulldown":
            return ["Grip a bit wider than shoulders", "Pull elbows down to your ribs", "No swinging"]
        case "dumbbell-biceps-curl", "cable-biceps-curl", "band-biceps-curl", "hammer-curl":
            return ["Elbows pinned to your sides", "Curl up and squeeze", "Lower slowly, no swinging"]
        case "dumbbell-triceps-extension":
            return ["Elbows point up", "Bend only at the elbows", "Keep your ribs down"]
        case "cable-triceps-pushdown", "band-triceps-pushdown":
            return ["Elbows tucked at your sides", "Push down until arms are straight", "Elbows stay still"]
        case "plank", "side-plank":
            return ["Elbows under shoulders", "Straight line, head to heels", "Breathe and stay tight"]
        case "dead-bug":
            return ["Lower back stays on the floor", "Reach opposite arm and leg", "Move slowly, switch sides"]
        case "cable-crunch":
            return ["Rope beside your head", "Curl ribs toward hips", "Hips stay still"]
        case "front-raise":
            return ["Soft bend in the elbows", "Raise to shoulder height", "No leaning back"]
        case "lateral-raise":
            return ["Soft bend in the elbows", "Lift out to shoulder height", "Lower slowly"]
        case "calf-raise":
            return ["Weight on the balls of your feet", "Rise high and pause", "Lower heels all the way"]
        case "seated-leg-extension":
            return ["Back against the pad", "Straighten your knees", "Lower slowly"]
        case "dumbbell-fly":
            return ["Soft bend in the elbows", "Open arms until you feel a chest stretch", "Hug the weights back up"]
        case "bench-dips":
            return ["Hands on the bench edge", "Lower to 90° elbows", "Shoulders down, back close to the bench"]
        case "lying-leg-curl":
            return ["Hips stay on the pad", "Curl heels toward your glutes", "Lower slowly"]
        case "crunch":
            return ["Knees bent, feet flat", "Curl ribs toward hips", "Don't pull on your neck"]
        case "lying-leg-raise":
            return ["Lower back pressed down", "Raise straight legs to vertical", "Lower without arching"]
        case "mountain-climbers":
            return ["Hands under shoulders", "Drive knees toward your chest", "Keep hips level"]
        case "step-ups":
            return ["Whole foot on the box", "Push through the top leg", "Step down with control"]
        case "dumbbell-shrug":
            return ["Arms straight", "Lift shoulders toward ears", "Pause, then lower"]
        case "face-pull":
            return ["Rope at face height", "Pull toward your eyes, elbows high", "Squeeze shoulder blades"]
        case "brisk-walk":
            return ["Easy pace, you can still talk", "Relaxed shoulders, swing your arms", "20–30 minutes"]
        case "cat-cow-mobility":
            return ["Hands under shoulders, knees under hips", "Round your back, then let it dip", "Move with your breath"]
        case "standing-hamstring-stretch":
            return ["Soft knees", "Hinge forward until you feel a stretch", "Hold and breathe, no bouncing"]
        default:
            return ["Start light and controlled", "Use a comfortable range", "Stop if you feel pain"]
        }
    }
}
