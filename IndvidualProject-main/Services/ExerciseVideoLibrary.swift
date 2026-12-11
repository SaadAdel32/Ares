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
            "Hammer Curl", "Front Raise", "Calf Raise", "Seated Leg Extension"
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
        return nil
    }
}

/// Exercise-specific technique cues shown under the demonstration.
nonisolated enum ExerciseTechniqueTips {
    static func tips(for slug: String) -> [String] {
        switch slug {
        case "push-ups", "incline-push-ups", "knee-push-ups", "decline-push-ups":
            return ["Hands just wider than your shoulders, body in one straight line.",
                    "Lower your chest until your elbows are about 90°, elbows angled back ~45°.",
                    "Brace your core and glutes so your hips don't sag or pike."]
        case "close-grip-push-ups":
            return ["Hands under your shoulders, elbows brushing your sides.",
                    "Lower under control until your chest nears the floor.",
                    "Press back up by straightening your elbows; keep the body rigid."]
        case "pike-push-ups":
            return ["Hips high so your body forms an upside-down V.",
                    "Bend your elbows to lower the top of your head toward the floor in front of your hands.",
                    "Press back up through your shoulders; keep your legs as straight as you comfortably can."]
        case "dumbbell-bench-press", "barbell-bench-press", "dumbbell-floor-press":
            return ["Feet planted, shoulder blades squeezed together and down.",
                    "Lower the weight to the middle of your chest with elbows about 45° from your body.",
                    "Press straight up without bouncing; use a spotter for heavy barbell sets."]
        case "chest-press-machine", "resistance-band-chest-press":
            return ["Handles at mid-chest height, shoulder blades back.",
                    "Press forward until your arms are straight but not locked.",
                    "Return slowly until your hands are beside your chest."]
        case "dumbbell-shoulder-press", "overhead-press", "band-overhead-press":
            return ["Start with the weight at shoulder height, wrists stacked over elbows.",
                    "Press straight up, moving your head back slightly to clear the path.",
                    "Brace your core and squeeze your glutes; don't lean back."]
        case "bodyweight-squats", "goblet-squats", "barbell-squats", "band-squats":
            return ["Feet about shoulder-width, toes slightly out.",
                    "Sit your hips back and down; knees track over your toes.",
                    "Keep your chest up and heels down, then drive back up through the whole foot."]
        case "reverse-lunges", "dumbbell-lunges":
            return ["Step back far enough that both knees reach about 90° at the bottom.",
                    "Lower the back knee toward the floor, keeping your torso tall.",
                    "Push through the front heel to return; alternate or finish one side."]
        case "leg-press":
            return ["Feet shoulder-width on the platform, lower back against the pad.",
                    "Lower until your knees are about 90° without your hips lifting.",
                    "Press through your heels; don't lock your knees at the top."]
        case "glute-bridges", "single-leg-glute-bridges":
            return ["Feet flat and close to your hips, arms on the floor.",
                    "Drive through your heels to lift your hips until knees, hips and shoulders line up.",
                    "Squeeze your glutes at the top; don't arch your lower back."]
        case "dumbbell-romanian-deadlift", "barbell-romanian-deadlift", "band-good-mornings":
            return ["Soft knees; push your hips back as the weight slides down your legs.",
                    "Keep your back flat and the weight close; stop when you feel a hamstring stretch.",
                    "Drive your hips forward to stand tall."]
        case "inverted-rows", "one-arm-dumbbell-row", "seated-cable-row", "band-rows":
            return ["Keep a flat back and your shoulders down, away from your ears.",
                    "Pull your elbows back toward your hips and squeeze your shoulder blades.",
                    "Lower slowly to a full arm's length."]
        case "pull-ups", "assisted-pull-ups", "lat-pulldown", "band-lat-pulldown":
            return ["Grip slightly wider than your shoulders.",
                    "Pull your elbows down toward your ribs; lead with your chest.",
                    "Return under control to straight arms without swinging."]
        case "dumbbell-biceps-curl", "cable-biceps-curl", "band-biceps-curl", "hammer-curl":
            return ["Elbows pinned to your sides; only your forearms move.",
                    "Curl up until your forearms are vertical, then squeeze.",
                    "Lower slowly to straight arms; don't swing your body."]
        case "dumbbell-triceps-extension":
            return ["Hold one dumbbell overhead with both hands, elbows pointing up.",
                    "Lower it behind your head by bending only at the elbows.",
                    "Straighten your arms to press it back up; keep your ribs down."]
        case "cable-triceps-pushdown", "band-triceps-pushdown":
            return ["Elbows tucked at your sides, slight forward lean.",
                    "Push down until your arms are straight.",
                    "Let your forearms rise to about 90° without your elbows drifting forward."]
        case "plank", "side-plank":
            return ["Elbows under your shoulders.",
                    "Hold a straight line from head to heels; don't let your hips sag or rise.",
                    "Breathe steadily and keep your core and glutes tight."]
        case "dead-bug":
            return ["Lower back pressed gently into the floor throughout.",
                    "Slowly extend one arm overhead and the opposite leg out.",
                    "Return to the start and switch sides; move only as far as your back stays flat."]
        case "cable-crunch":
            return ["Kneel facing the machine with the rope beside your head.",
                    "Curl your ribs toward your hips; keep your hips still.",
                    "Return slowly, feeling your abs stretch."]
        case "front-raise":
            return ["Stand tall with a slight bend in your elbows.",
                    "Raise the weights in front of you to shoulder height.",
                    "Lower slowly; don't lean back or swing."]
        case "calf-raise":
            return ["Stand tall with your weight over the balls of your feet.",
                    "Rise as high as you can onto your toes and pause.",
                    "Lower your heels slowly all the way down."]
        case "seated-leg-extension":
            return ["Sit tall with your back against the pad.",
                    "Straighten your knees to lift the pad until your legs are almost straight.",
                    "Lower slowly; don't let the weight drop."]
        default:
            return ["Start with a manageable resistance and a controlled tempo.",
                    "Use a comfortable range of motion; stop if you feel pain.",
                    "Follow the demonstration for exercise-specific form."]
        }
    }
}
