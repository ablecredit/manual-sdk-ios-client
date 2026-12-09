import AbleCredit
import Foundation

/// JSON with key order kept (org.json + LinkedHashMap on Android).
indirect enum PJ: Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case null
    case object([(String, PJ)])
    case array([PJ])

    static func == (lhs: PJ, rhs: PJ) -> Bool { lhs.jsonValue == rhs.jsonValue }

    var objectEntries: [(String, PJ)]? { if case .object(let entries) = self { return entries }; return nil }
    var arrayItems: [PJ]? { if case .array(let items) = self { return items }; return nil }

    subscript(key: String) -> PJ? {
        objectEntries?.first { $0.0 == key }?.1
    }

    /// For the SDK call.
    var jsonValue: JSONValue {
        switch self {
        case .string(let value): return .string(value)
        case .number(let value): return .number(value)
        case .bool(let value): return .bool(value)
        case .null: return .null
        case .object(let entries): return .object(Dictionary(entries.map { ($0.0, $0.1.jsonValue) }, uniquingKeysWith: { _, last in last }))
        case .array(let items): return .array(items.map(\.jsonValue))
        }
    }

    /// Value shown in an editor field: "" for null, compact JSON for objects and arrays.
    var editorText: String {
        switch self {
        case .string(let value): return value
        case .number(let value): return Self.numberText(value)
        case .bool(let value): return value ? "true" : "false"
        case .null: return ""
        case .object, .array: return toJSONString(indent: 0)
        }
    }

    /// Label suffix by type.
    var typeSuffix: String {
        switch self {
        case .number: return " (number)"
        case .bool: return " (true/false)"
        case .object: return " (JSON object)"
        case .array: return " (JSON array)"
        default: return ""
        }
    }

    /// Reads editor text back as the original value's type (PayloadSectionEditor.values()).
    func coerce(_ text: String) -> PJ {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch self {
        case .number:
            if let value = Double(trimmed) { return .number(value) }
            return .string(text)
        case .bool:
            if trimmed == "true" { return .bool(true) }
            if trimmed == "false" { return .bool(false) }
            return .string(text)
        case .object, .array:
            if let data = trimmed.data(using: .utf8), let parsed = try? PJ.parse(data) { return parsed }
            return .string(text)
        default:
            return .string(text)
        }
    }

    // MARK: Printing (org.json toString(2): `"key": value`, `/` escaped as `\/`)

    func toJSONString(indent: Int) -> String {
        var out = ""
        write(&out, indent: indent, level: 0)
        return out
    }

    private func write(_ out: inout String, indent: Int, level: Int) {
        let pad = String(repeating: " ", count: indent * (level + 1))
        let closePad = String(repeating: " ", count: indent * level)
        let newline = indent > 0 ? "\n" : ""
        switch self {
        case .string(let value): out += Self.quote(value)
        case .number(let value): out += Self.numberText(value)
        case .bool(let value): out += value ? "true" : "false"
        case .null: out += "null"
        case .object(let entries):
            if entries.isEmpty { out += "{}"; return }
            out += "{" + newline
            for (index, (key, value)) in entries.enumerated() {
                out += pad + Self.quote(key) + (indent > 0 ? ": " : ":")
                value.write(&out, indent: indent, level: level + 1)
                out += (index < entries.count - 1 ? "," : "") + newline
            }
            out += closePad + "}"
        case .array(let items):
            if items.isEmpty { out += "[]"; return }
            out += "[" + newline
            for (index, item) in items.enumerated() {
                out += pad
                item.write(&out, indent: indent, level: level + 1)
                out += (index < items.count - 1 ? "," : "") + newline
            }
            out += closePad + "]"
        }
    }

    private static func quote(_ value: String) -> String {
        var result = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "/": result += "\\/"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            default:
                if scalar.value < 0x20 { result += String(format: "\\u%04x", scalar.value) } else { result.unicodeScalars.append(scalar) }
            }
        }
        return result + "\""
    }

    private static func numberText(_ value: Double) -> String {
        if value.rounded() == value, abs(value) < 1e15 { return String(Int64(value)) }
        return String(value)
    }

    // MARK: Parsing (keeps key order)

    static func parse(_ data: Data) throws -> PJ {
        var parser = Parser(bytes: Array(data))
        let value = try parser.value()
        parser.skipSpace()
        guard parser.index == parser.bytes.count else { throw SampleError("Trailing characters") }
        return value
    }

    private struct Parser {
        let bytes: [UInt8]
        var index = 0

        mutating func skipSpace() {
            while index < bytes.count, [0x20, 0x0A, 0x0D, 0x09].contains(bytes[index]) { index += 1 }
        }

        mutating func value() throws -> PJ {
            skipSpace()
            guard index < bytes.count else { throw SampleError("Unexpected end") }
            switch bytes[index] {
            case UInt8(ascii: "{"):
                index += 1
                var entries: [(String, PJ)] = []
                skipSpace()
                if index < bytes.count, bytes[index] == UInt8(ascii: "}") { index += 1; return .object(entries) }
                while true {
                    skipSpace()
                    guard case .string(let key) = try value() else { throw SampleError("Expected key") }
                    skipSpace()
                    guard index < bytes.count, bytes[index] == UInt8(ascii: ":") else { throw SampleError("Expected :") }
                    index += 1
                    entries.append((key, try value()))
                    skipSpace()
                    guard index < bytes.count else { throw SampleError("Unexpected end") }
                    if bytes[index] == UInt8(ascii: ",") { index += 1; continue }
                    if bytes[index] == UInt8(ascii: "}") { index += 1; return .object(entries) }
                    throw SampleError("Expected , or }")
                }
            case UInt8(ascii: "["):
                index += 1
                var items: [PJ] = []
                skipSpace()
                if index < bytes.count, bytes[index] == UInt8(ascii: "]") { index += 1; return .array(items) }
                while true {
                    items.append(try value())
                    skipSpace()
                    guard index < bytes.count else { throw SampleError("Unexpected end") }
                    if bytes[index] == UInt8(ascii: ",") { index += 1; continue }
                    if bytes[index] == UInt8(ascii: "]") { index += 1; return .array(items) }
                    throw SampleError("Expected , or ]")
                }
            case UInt8(ascii: "\""):
                index += 1
                var scalars = String.UnicodeScalarView()
                while index < bytes.count, bytes[index] != UInt8(ascii: "\"") {
                    if bytes[index] == UInt8(ascii: "\\"), index + 1 < bytes.count {
                        index += 1
                        switch bytes[index] {
                        case UInt8(ascii: "n"): scalars.append("\n")
                        case UInt8(ascii: "t"): scalars.append("\t")
                        case UInt8(ascii: "r"): scalars.append("\r")
                        case UInt8(ascii: "u"):
                            let hex = String(decoding: bytes[(index + 1)...min(index + 4, bytes.count - 1)], as: UTF8.self)
                            if let code = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(code) { scalars.append(scalar) }
                            index += 4
                        default: scalars.append(Unicode.Scalar(bytes[index]))
                        }
                        index += 1
                    } else {
                        let start = index
                        while index < bytes.count, bytes[index] != UInt8(ascii: "\""), bytes[index] != UInt8(ascii: "\\") { index += 1 }
                        scalars.append(contentsOf: String(decoding: bytes[start..<index], as: UTF8.self).unicodeScalars)
                    }
                }
                index += 1
                return .string(String(scalars))
            default:
                let start = index
                while index < bytes.count, !",]} \n\r\t".utf8.contains(bytes[index]) { index += 1 }
                let token = String(decoding: bytes[start..<index], as: UTF8.self)
                switch token {
                case "true": return .bool(true)
                case "false": return .bool(false)
                case "null": return .null
                default:
                    guard let number = Double(token) else { throw SampleError("Invalid token \(token)") }
                    return .number(number)
                }
            }
        }
    }
}

/// `SampleLoanCaseData.buildCreateLoanPayload`: the default create-application payload.
enum SampleLoanCaseData {
    static func buildCreateLoanPayload(caseReference: String?, userName: String?, branchName: String?,
                                       product: String, businessModel: String) -> PJ {
        let name = (userName ?? "").isEmpty ? "Shwetanka Srivastava" : userName!
        return .object([
            ("reference_id", .string(caseReference ?? "")),
            ("applicant_id", .string("CUST-20251017-1234")),
            ("applicant_type", .string("primary")),
            ("persona", .string(businessModel)),
            ("source_system", .string("ios-sdk")),
            ("user", .object([("mobile", .string("3211233211"))])),
            ("branch", .object([("id", .string("ML1348")), ("name", .string(branchName ?? ""))])),
            ("data", .object([
                ("borrower_details", .object([
                    ("state_name", .string("karnataka")),
                    ("entity_type", .string("individual")),
                    ("name", .string(name)),
                    ("dob", .string("24/01/1988")),
                    ("mobile", .string("8197837043")),
                    ("owner_of_business", .string("Yes")),
                ])),
                ("co_borrower_details", .array([.object([
                    ("entity_type", .string("individual")),
                    ("name", .string("Shwetanka Srivastava")),
                    ("dob", .string("24/01/1988")),
                    ("relation", .string("Brother")),
                    ("occupation", .string("IT Professional")),
                    ("owner_of_business", .string("No")),
                ])])),
                ("employment_details", .object([
                    ("employer_name", .string("optimus")),
                    ("employer_contact_number", .string("9873654210")),
                    ("doj", .string("14/10/2020")),
                    ("nature_of_employment", .string("Full-Time")),
                    ("total_experience", .string("36")),
                    ("working_location", .string("#23, Bangalore")),
                    ("working_days_in_month", .string("28")),
                    ("per_day_earnings", .string("500")),
                    ("per_month_earnings", .string("30000")),
                ])),
                ("loan_details", .object([
                    ("date_of_incorporation", .string("20/03/2000")),
                    ("sole_owner", .string("no")),
                    ("constitution", .string("Limited Liability Partners")),
                    ("quantum_of_loan", .string("500000")),
                    ("loan_tenure_in_months", .string("60")),
                    ("purpose_of_loan", .string("Business expansion")),
                ])),
                ("business_profile", .object([
                    ("product", .string(product)),
                    ("business_model", .string(businessModel)),
                    ("industry", .string("Fashion Apparel")),
                ])),
            ])),
        ])
    }
}
