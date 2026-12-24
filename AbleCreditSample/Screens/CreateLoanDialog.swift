import AbleCredit
import SwiftUI

/// Result of the create form (`OnCreateRequested`).
struct CreateLoanResult {
    let loanReference: String
    let userName: String
    let branchName: String
    let product: String
    let businessModel: String
    let payload: PJ
}

/// "Create loan case" / "Client screen": the tabbed create-application form.
enum CreateLoanDialog {
    @MainActor
    static func show(title: String? = nil, onCreate: @escaping (CreateLoanResult) -> Void) {
        var id = UUID()
        id = Overlays.shared.present(.dialog) {
            CreateLoanView(title: title ?? "Create loan case", close: { Overlays.shared.dismiss(id) }, onCreate: onCreate)
        }
    }
}

// MARK: - Model

struct PayloadField: Identifiable {
    let id = UUID()
    let key: String
    let original: PJ
    var text: String
}

struct PayloadSection: Identifiable {
    let id = UUID()
    var title: String?
    var fields: [PayloadField]

    init(title: String?, objectEntries: [(String, PJ)], hidden: Set<String> = []) {
        self.title = title
        fields = objectEntries.filter { !hidden.contains($0.0) }.map { PayloadField(key: $0.0, original: $0.1, text: $0.1.editorText) }
    }

    var values: [(String, PJ)] { fields.map { ($0.key, $0.original.coerce($0.text)) } }
}

@MainActor
final class CreateLoanModel: ObservableObject {
    enum Tab: Hashable { case caseTab, applicant, object(String), list(String), submit }

    static let tabTitles: [String: String] = [
        "borrower_details": "Borrower", "co_borrower_details": "Co-borrowers", "employment_details": "Employment",
        "loan_details": "Loan", "business_profile": "Business",
    ]

    let template = SampleLoanCaseData.buildCreateLoanPayload(caseReference: "", userName: "", branchName: "", product: "", businessModel: "")

    // Case tab
    @Published var reference: String
    @Published var product: String
    @Published var businessModel = ""
    // Prefilled like the Android sample: the server rejects an empty branch.name with a 400.
    @Published var userName = "Rahul Sharma"
    @Published var branchName = "Andheri West Branch"
    @Published var products = CustomItems.products
    @Published var personas: [String] = []
    @Published var personasLoading = true
    @Published var personasFailed = false

    // Other tabs
    @Published var application: PayloadSection
    @Published var rootObjects: [(key: String, section: PayloadSection)] = []
    @Published var dataScalars: PayloadSection?
    @Published var objectSections: [String: PayloadSection] = [:]
    @Published var listSections: [String: [PayloadSection]] = [:]
    @Published var tabs: [(Tab, String)] = []
    @Published var selected = 0

    /// Paths the Case tab owns; they are hidden from the other tabs and always written on submit.
    static let ownedHidden: [String: Set<String>] = [
        "": ["reference_id", "persona"], "branch": ["name"], "borrower_details": ["name"], "business_profile": ["product", "business_model"],
    ]

    init() {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd"
        reference = "LN-REF-\(formatter.string(from: Date()))-\(String(format: "%04d", Int(Int64(Date().timeIntervalSince1970 * 1000) % 10000)))"
        product = CustomItems.products.first ?? "LAP"
        let root = template.objectEntries ?? []
        application = PayloadSection(title: "APPLICATION", objectEntries: root.filter { $0.1.objectEntries == nil && $0.1.arrayItems == nil },
                                     hidden: Self.ownedHidden[""]!)
        var tabs: [(Tab, String)] = [(.caseTab, "Case"), (.applicant, "Applicant")]
        for (key, value) in root where key != "data" {
            if let entries = value.objectEntries {
                rootObjects.append((key, PayloadSection(title: Self.sectionLabel(key), objectEntries: entries, hidden: Self.ownedHidden[key] ?? [])))
            }
        }
        let data = template["data"]?.objectEntries ?? []
        let scalars = data.filter { $0.1.objectEntries == nil && $0.1.arrayItems == nil }
        dataScalars = scalars.isEmpty ? nil : PayloadSection(title: "DATA", objectEntries: scalars)
        for (key, value) in data {
            let title = Self.tabTitles[key] ?? Self.titleCase(key)
            if let entries = value.objectEntries {
                objectSections[key] = PayloadSection(title: Self.sectionLabel(key), objectEntries: entries, hidden: Self.ownedHidden[key] ?? [])
                tabs.append((.object(key), title))
            } else if let items = value.arrayItems {
                listSections[key] = items.compactMap(\.objectEntries).map { PayloadSection(title: nil, objectEntries: $0) }
                tabs.append((.list(key), title))
            }
        }
        tabs.append((.submit, "Submit"))
        self.tabs = tabs
    }

    static func sectionLabel(_ key: String) -> String { key.replacingOccurrences(of: "_", with: " ").uppercased() }

    static func titleCase(_ key: String) -> String {
        key.replacingOccurrences(of: "_details", with: "").replacingOccurrences(of: "_", with: " ").capitalized
    }

    static func itemLabel(_ key: String) -> String {
        var label = sectionLabel(key).replacingOccurrences(of: " DETAILS", with: "")
        if label.hasSuffix("S") { label.removeLast() }
        return label
    }

    func loadPersonas() async {
        personasLoading = true
        let list = (try? await AbleCreditCore.shared.getPersonas(forceRefresh: true)) ?? []
        personasLoading = false
        if list.isEmpty {
            personasFailed = true
        } else {
            personasFailed = false
            personas = list
            businessModel = list[0]
        }
    }

    func buildPayload() -> PJ {
        var root = application.values
        for (key, section) in rootObjects { root.append((key, .object(section.values))) }
        var data = dataScalars?.values ?? []
        let templateData = template["data"]?.objectEntries ?? []
        for (key, value) in templateData {
            if value.objectEntries != nil, let section = objectSections[key] { data.append((key, .object(section.values))) }
        }
        for (key, value) in templateData where value.arrayItems != nil {
            data.append((key, .array((listSections[key] ?? []).map { .object($0.values) })))
        }
        root.append(("data", .object(data)))
        var payload = PJ.object(root)
        let fromCase = SampleLoanCaseData.buildCreateLoanPayload(
            caseReference: reference.trimmingCharacters(in: .whitespaces), userName: userName, branchName: branchName,
            product: product.trimmingCharacters(in: .whitespaces), businessModel: businessModel.trimmingCharacters(in: .whitespaces))
        for path in [["reference_id"], ["persona"], ["branch", "name"], ["data", "borrower_details", "name"],
                     ["data", "business_profile", "product"], ["data", "business_profile", "business_model"]] {
            if let value = Self.get(fromCase, path) { payload = Self.set(payload, path, value) }
        }
        return Self.orderLike(template, payload)
    }

    private static func get(_ value: PJ, _ path: [String]) -> PJ? {
        guard let first = path.first else { return value }
        guard let next = value[first] else { return nil }
        return get(next, Array(path.dropFirst()))
    }

    /// Writes only when the parent object exists.
    private static func set(_ value: PJ, _ path: [String], _ newValue: PJ) -> PJ {
        guard var entries = value.objectEntries, let first = path.first else { return value }
        if path.count == 1 {
            if let index = entries.firstIndex(where: { $0.0 == first }) { entries[index].1 = newValue } else { entries.append((first, newValue)) }
            return .object(entries)
        }
        guard let index = entries.firstIndex(where: { $0.0 == first }) else { return value }
        entries[index].1 = set(entries[index].1, Array(path.dropFirst()), newValue)
        return .object(entries)
    }

    private static func orderLike(_ template: PJ, _ value: PJ) -> PJ {
        guard let entries = value.objectEntries, let templateEntries = template.objectEntries else { return value }
        var ordered: [(String, PJ)] = []
        for (key, templateValue) in templateEntries {
            if let current = entries.first(where: { $0.0 == key })?.1 { ordered.append((key, orderLike(templateValue, current))) }
        }
        ordered += entries.filter { entry in !templateEntries.contains { $0.0 == entry.0 } }
        return .object(ordered)
    }
}

// MARK: - View

private struct CreateLoanView: View {
    let title: String
    let close: () -> Void
    let onCreate: (CreateLoanResult) -> Void
    @StateObject private var model = CreateLoanModel()

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.rubik(22, .bold)).foregroundColor(AC.white).kerning(0.44)
                Text("Defaults are filled in; adjust fields and continue.").font(.rubik(13)).foregroundColor(AC.white.opacity(0.9))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 24).padding(.top, 22).padding(.trailing, 24).padding(.bottom, 20)
            .background(AC.darkHeaderGradient)

            tabStrip
            Rectangle().fill(AC.divider).frame(height: 1)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Color.clear.frame(height: 0).id("top")
                        tabContent
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
                }
                .onChange(of: model.selected) { _ in proxy.scrollTo("top", anchor: .top) }
            }

            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", action: close).buttonStyle(TextButtonStyle())
                Button(model.selected == model.tabs.count - 1 ? "Submit" : "Next", action: positive).buttonStyle(TextButtonStyle())
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 16)
        }
        .background(AC.white)
        .clipShape(RoundedCornerShape(radius: 4, corners: [.topLeft, .topRight]))
        .clipShape(RoundedCornerShape(radius: 16, corners: [.bottomLeft, .bottomRight]))
        .task { await model.loadPersonas() }
    }

    private var tabStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(Array(model.tabs.enumerated()), id: \.offset) { index, tab in
                    Button { model.selected = index } label: {
                        VStack(spacing: 0) {
                            Spacer()
                            Text(tab.1).font(.rubik(14, .medium))
                                .foregroundColor(model.selected == index ? AC.black : AC.muted)
                                .fixedSize()
                            Spacer()
                            RoundedCornerShape(radius: 3, corners: [.topLeft, .topRight])
                                .fill(model.selected == index ? AC.black : Color.clear)
                                .frame(height: 3)
                                .padding(.horizontal, 12)
                        }
                        .frame(minWidth: 72)
                        .padding(.horizontal, 12)
                        .frame(height: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle())
                }
            }
        }
        .background(AC.white)
    }

    @ViewBuilder private var tabContent: some View {
        switch model.tabs[model.selected].0 {
        case .caseTab: caseTab
        case .applicant:
            SectionEditor(section: $model.application)
            ForEach(model.rootObjects.indices, id: \.self) { index in
                SectionEditor(section: Binding(get: { model.rootObjects[index].section }, set: { model.rootObjects[index].section = $0 }))
            }
            if model.dataScalars != nil {
                SectionEditor(section: Binding(get: { model.dataScalars! }, set: { model.dataScalars = $0 }))
            }
        case .object(let key):
            SectionEditor(section: Binding(get: { model.objectSections[key]! }, set: { model.objectSections[key] = $0 }))
        case .list(let key):
            listTab(key)
        case .submit:
            SectionLabel("CREATE APPLICATION PAYLOAD")
            Text("This exact JSON is sent to create the case. Go back to any tab to change it.")
                .font(.rubik(13)).foregroundColor(AC.muted).padding(.bottom, 12)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(model.buildPayload().toJSONString(indent: 2))
                    .font(.system(size: 12, design: .monospaced)).foregroundColor(AC.black)
                    .textSelection(.enabled)
                    .fixedSize()
                    .padding(12)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AC.fieldFill)
        }
    }

    private var caseTab: some View {
        VStack(alignment: .leading, spacing: 0) {
            OutlinedTextField(label: "Application ID", text: $model.reference, fill: AC.fieldFill, focusColor: AC.black)
            DropdownField(label: "Product", selection: $model.product, options: model.products, fill: AC.fieldFill)
                .padding(.top, 12)
            Button("+ Add custom product") {
                AddItemDialog.show(title: "Add custom product", keyHint: nil) { text in
                    if !model.products.contains(where: { $0.caseInsensitiveCompare(text) == .orderedSame }) {
                        CustomItems.addCustomProduct(text)
                        model.products.append(text)
                    }
                    model.product = text
                    Toast.show("\"\(text)\" added to products")
                }
            }
            .font(.rubik(12)).foregroundColor(AC.black)
            .padding(.horizontal, 6).padding(.vertical, 4)
            .padding(.top, 4).padding(.leading, 2)
            DropdownField(label: "Business model", selection: $model.businessModel, options: model.personas, fill: AC.fieldFill,
                          helper: model.personasLoading ? "Loading personas…" : nil,
                          error: model.personasFailed ? "Couldn't load personas from the server" : nil,
                          disabled: model.personasLoading || model.personasFailed)
                .padding(.top, 12)
            OutlinedTextField(label: "User name", text: $model.userName, fill: AC.fieldFill, focusColor: AC.black, capitalization: .words)
                .padding(.top, 12)
            OutlinedTextField(label: "Branch name", text: $model.branchName, fill: AC.fieldFill, focusColor: AC.black)
                .padding(.top, 12).padding(.bottom, 4)
        }
        .padding(.top, 18)
    }

    private func listTab(_ key: String) -> some View {
        let items = model.listSections[key] ?? []
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, _ in
                SectionEditor(section: Binding(get: { model.listSections[key]![index] }, set: { model.listSections[key]![index] = $0 }),
                              titleOverride: "\(CreateLoanModel.itemLabel(key)) \(index + 1)") {
                    model.listSections[key]!.remove(at: index)
                }
            }
            HStack {
                Spacer()
                Button("+ Add " + String((CreateLoanModel.tabTitles[key] ?? key).dropLast()).lowercased()) {
                    let first = model.template["data"]?[key]?.arrayItems?.first?.objectEntries ?? []
                    let blank = first.map { entry -> (String, PJ) in
                        if case .string = entry.1 { return (entry.0, .string("")) }
                        return entry
                    }
                    model.listSections[key, default: []].append(PayloadSection(title: nil, objectEntries: blank))
                }
                .buttonStyle(TextButtonStyle(color: AC.black, size: 12))
            }
        }
    }

    private func positive() {
        if model.selected < model.tabs.count - 1 {
            model.selected += 1
            return
        }
        let product = model.product.trimmingCharacters(in: .whitespaces)
        let businessModel = model.businessModel.trimmingCharacters(in: .whitespaces)
        if product.isEmpty || businessModel.isEmpty {
            model.selected = 0
            Toast.show("Select product and business model")
            return
        }
        Toast.show("Creating loan...")
        let result = CreateLoanResult(loanReference: model.reference.trimmingCharacters(in: .whitespaces), userName: model.userName,
                                      branchName: model.branchName, product: product, businessModel: businessModel,
                                      payload: model.buildPayload())
        close()
        onCreate(result)
    }
}

/// `PayloadSectionEditor`: one flat object as removable key/value fields plus "+ Add field".
private struct SectionEditor: View {
    @Binding var section: PayloadSection
    var titleOverride: String?
    var onRemove: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title = titleOverride ?? section.title {
                HStack(alignment: .center) {
                    SectionLabel(title)
                    if let onRemove {
                        Button("Remove", action: onRemove).buttonStyle(TextButtonStyle(color: AC.red, size: 12)).padding(.top, 12)
                    }
                }
            }
            ForEach($section.fields) { $field in
                OutlinedTextField(label: field.key + field.original.typeSuffix, text: $field.text, fill: AC.fieldFill, focusColor: AC.black,
                                  keyboard: { if case .number = field.original { return .numbersAndPunctuation }; return .default }(),
                                  capitalization: .never, autocorrect: false,
                                  endIcon: Image("ic_close"), endIconColor: AC.muted,
                                  onEndIcon: { section.fields.removeAll { $0.id == field.id } })
                    .padding(.bottom, 12)
            }
            HStack {
                Spacer()
                Button("+ Add field") {
                    AddItemDialog.show(title: "Add field", keyHint: "Field key (e.g. pan_number)") { key in
                        if !section.fields.contains(where: { $0.key == key }) {
                            section.fields.append(PayloadField(key: key, original: .null, text: ""))
                        }
                    }
                }
                .buttonStyle(TextButtonStyle(color: AC.black, size: 12))
                .padding(.trailing, -4)
            }
        }
    }
}

/// "Add custom product" / "Add field".
enum AddItemDialog {
    @MainActor
    static func show(title: String, keyHint: String?, onAdd: @escaping (String) -> Void) {
        var id = UUID()
        id = Overlays.shared.present(.dialog) {
            AddItemView(title: title, keyHint: keyHint, close: { Overlays.shared.dismiss(id) }, onAdd: onAdd)
        }
    }
}

private struct AddItemView: View {
    let title: String
    let keyHint: String?
    let close: () -> Void
    let onAdd: (String) -> Void
    @State private var text = ""
    @State private var error: String?

    var body: some View {
        MaterialDialog(title: title) {
            OutlinedTextField(label: keyHint ?? "Enter value", text: $text, fill: AC.fieldFill, focusColor: AC.black,
                              capitalization: keyHint == nil ? .words : .never, autocorrect: keyHint == nil, error: error)
                .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 8)
        } buttons: {
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", action: close).buttonStyle(TextButtonStyle())
                Button("Add") {
                    let value = text.trimmingCharacters(in: .whitespaces)
                    if value.isEmpty { error = "Please enter a value"; return }
                    close()
                    onAdd(value)
                }
                .buttonStyle(TextButtonStyle())
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 16)
        }
    }
}
