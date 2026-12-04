
import Foundation

// MARK: - USDA Search Response

struct USDAFoodSearchResponse: Codable {
    let foods: [USDAFood]
}

// MARK: - USDA Food Model

struct USDAFood: Codable, Identifiable {

    let fdcId: Int
    let description: String
    let foodNutrients: [USDANutrient]?

    var id: Int {
        fdcId
    }

    var calories: Double {
        nutrientValue(1008)
    }

    var protein: Double {
        nutrientValue(1003)
    }

    var carbs: Double {
        nutrientValue(1005)
    }

    var fat: Double {
        nutrientValue(1004)
    }

    private func nutrientValue(_ id: Int) -> Double {

        guard let nutrients = foodNutrients else {
            return 0
        }

        return nutrients.first {
            $0.nutrientId == id
        }?.value ?? 0
    }
}

// MARK: - USDA Nutrient Model

struct USDANutrient: Codable {

    let nutrientId: Int?
    let nutrientName: String?
    let unitName: String?
    let value: Double?
}

// MARK: - USDA Food Service

final class USDAFoodService {

    // Replace this placeholder with your new USDA API key.
    // Do not share or commit your real key publicly.
    private let apiKey = "yib8UT2d2s0KLcH9ROara0QSp1gmibWcxL5lKkt8"

    private let baseURL =
        "https://api.nal.usda.gov/fdc/v1/foods/search"

    // MARK: - Search Foods

    func searchFoods(
        query: String
    ) async throws -> [USDAFood] {

        // Check that the search is not empty.

        let cleanedQuery = query.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        guard !cleanedQuery.isEmpty else {
            return []
        }

        // Build the USDA API URL.

        guard var components = URLComponents(
            string: baseURL
        ) else {
            throw URLError(.badURL)
        }

        components.queryItems = [

            URLQueryItem(
                name: "api_key",
                value: apiKey
            ),

            URLQueryItem(
                name: "query",
                value: cleanedQuery
            ),

            URLQueryItem(
                name: "pageSize",
                value: "25"
            )
        ]

        guard let url = components.url else {
            throw URLError(.badURL)
        }

        // Create the API request.

        var request = URLRequest(url: url)

        request.httpMethod = "GET"

        request.timeoutInterval = 30

        request.setValue(
            "application/json",
            forHTTPHeaderField: "Accept"
        )

        // Send the request.

        let (data, response) =
            try await URLSession.shared.data(
                for: request
            )

        // Validate the server response.

        guard let httpResponse =
                response as? HTTPURLResponse else {

            throw URLError(.badServerResponse)
        }

        print(
            "USDA HTTP STATUS:",
            httpResponse.statusCode
        )

        // MARK: - Handle HTTP Errors

        switch httpResponse.statusCode {

        case 200:
            break

        case 401, 403:

            throw NSError(
                domain: "USDA",
                code: httpResponse.statusCode,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "USDA API access was denied. Please check your API key."
                ]
            )

        case 429:

            throw NSError(
                domain: "USDA",
                code: 429,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "USDA API request limit reached. Please try again later."
                ]
            )

        case 500...599:

            throw NSError(
                domain: "USDA",
                code: httpResponse.statusCode,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "USDA server is temporarily unavailable. Please try again later."
                ]
            )

        default:

            throw NSError(
                domain: "USDA",
                code: httpResponse.statusCode,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "USDA API returned HTTP \(httpResponse.statusCode)."
                ]
            )
        }

        // MARK: - Decode USDA Response

        do {

            let result = try JSONDecoder().decode(
                USDAFoodSearchResponse.self,
                from: data
            )

            print(
                "USDA FOODS FOUND:",
                result.foods.count
            )

            // Remove entries with missing or invalid
            // calorie information.

            let validFoods = result.foods.filter {

                $0.calories.isFinite &&
                $0.calories > 0
            }

            // Remove duplicate foods based on FDC ID.

            var seenIDs = Set<Int>()

            let uniqueFoods = validFoods.filter { food in

                seenIDs.insert(food.fdcId).inserted
            }

            return uniqueFoods

        } catch {

            print(
                "USDA DECODING ERROR:",
                error.localizedDescription
            )

            throw error
        }
    }
}
