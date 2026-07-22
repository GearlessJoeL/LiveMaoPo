import Foundation

/// Pure device identity rules shared by USB/PTP discovery and unit tests.
public enum AndroidDeviceIdentity {
    private static let compatibleVendorTokens = ["oppo", "oplus", "oneplus", "realme"]

    private static let knownOPPOModels = BundledOPPODeviceModels.names

    public static func isOPPOCompatible(
        model: String?,
        manufacturer: String?,
        brand: String?,
        marketName: String?
    ) -> Bool {
        let identifiers = [model, manufacturer, brand, marketName]
            .compactMap { $0?.lowercased() }
        if identifiers.contains(where: { value in
            compatibleVendorTokens.contains(where: value.contains)
        }) {
            return true
        }

        // A positive manufacturer/brand from another vendor is stronger evidence than
        // a short model-code collision in the bundled catalog (for example "C00").
        if normalized(manufacturer) != nil || normalized(brand) != nil { return false }

        guard let model = normalized(model) else { return false }
        return knownOPPOModels[model.uppercased()] != nil
    }

    public static func displayName(model: String?, marketName: String?) -> String {
        if let marketName = normalized(marketName) { return marketName }
        if let model = normalized(model) {
            return knownOPPOModels[model.uppercased()] ?? model
        }
        return "未知设备"
    }

    public static func hasKnownManufacturer(manufacturer: String?, brand: String?) -> Bool {
        normalized(manufacturer) != nil || normalized(brand) != nil
    }

    private static func normalized(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty, value.lowercased() != "unknown" else { return nil }
        return value
    }
}
