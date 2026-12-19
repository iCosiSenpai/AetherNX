import Foundation

// The AetherNX tools' messages in the person's language (docs/frontends.md, Messages in the player's language). The tools write English, and beside
// a text a front end may translate, `<field>_i18n`: a code and named arguments. Studio and the companion render the code through their own tables,
// Tools (studio/Resources/<language>.lproj/Tools.strings) and Engine (dm/i18n/<language>.lproj/Engine.strings), and show the English whenever
// a code, a form or an argument is missing, so a newer engine never shows a broken sentence. Studio compiles this file too (studio/build.sh).

/// One message: its code and its arguments. Decodes from the `_i18n` object of the tools' JSON.
struct ToolMessage: Codable, Hashable, Sendable {
    var code: String
    var args: [String: ToolArgument]

    init(code: String, args: [String: ToolArgument] = [:]) {
        self.code = code
        self.args = args
    }

    /// From a value as JSONSerialization reads it: nil for anything that is not `{"code": String, "args": {…}}`.
    init?(json: Any?) {
        guard let object = json as? [String: Any], let code = object["code"] as? String, !code.isEmpty else { return nil }
        var args: [String: ToolArgument] = [:]
        for (name, value) in object["args"] as? [String: Any] ?? [:] {
            guard let argument = ToolArgument(json: value) else { return nil }
            args[name] = argument
        }
        self.init(code: code, args: args)
    }

    private enum CodingKeys: String, CodingKey { case code, args }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decode(String.self, forKey: .code)
        args = try c.decodeIfPresent([String: ToolArgument].self, forKey: .args) ?? [:]
    }
}

/// An argument: a string, an integer (a quantity, written with the locale's digits), a number, a list of strings, or a message of its own.
indirect enum ToolArgument: Codable, Hashable, Sendable {
    case text(String)
    case integer(Int)
    case number(Double)
    case list([String])
    case message(ToolMessage)

    init?(json: Any) {
        switch json {
        case let value as String: self = .text(value)
        case let value as NSNumber:
            if CFGetTypeID(value) == CFBooleanGetTypeID() { return nil }
            if CFNumberIsFloatType(value) { self = .number(value.doubleValue) } else { self = .integer(value.intValue) }
        case let value as [Any]:
            let strings = value.compactMap { $0 as? String }
            guard strings.count == value.count else { return nil }
            self = .list(strings)
        case let value as [String: Any]:
            guard let message = ToolMessage(json: value) else { return nil }
            self = .message(message)
        default: return nil
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let value = try? c.decode(Int.self) { self = .integer(value) }
        else if let value = try? c.decode(Double.self) { self = .number(value) }
        else if let value = try? c.decode(String.self) { self = .text(value) }
        else if let value = try? c.decode([String].self) { self = .list(value) }
        else { self = .message(try c.decode(ToolMessage.self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .text(let value): try c.encode(value)
        case .integer(let value): try c.encode(value)
        case .number(let value): try c.encode(value)
        case .list(let value): try c.encode(value)
        case .message(let value): try c.encode(value)
        }
    }
}

/// A text of the tools as they wrote it, with its message when they gave one: what a reader keeps, to show in the person's language when shown.
struct ToolLine: Hashable, Sendable {
    var english: String
    var message: ToolMessage?

    init(_ english: String, _ message: ToolMessage? = nil) {
        self.english = english
        self.message = message
    }

    /// The field `name` of a JSON event, with its `name_i18n`.
    init(_ event: [String: Any], _ name: String) {
        self.init(event[name] as? String ?? "", ToolMessage(json: event[name + "_i18n"]))
    }

    /// In the app's language when the message renders, else the English.
    var text: String { ToolText.render(english, message) }
}

enum ToolText {
    /// The tables a code is looked up in, in this order.
    static let tables = ["Tools", "Engine"]
    private static let missing = "\u{0}"
    private static var field: Regex<(Substring, Substring)> { #/\{([a-z][a-z0-9_]*)\}/# }

    /// The English text, or its message in the app's language when the message renders.
    static func render(_ english: String, _ message: ToolMessage?, bundle: Bundle = .main) -> String {
        message.flatMap { render($0, bundle: bundle) } ?? english
    }

    /// The message in the bundle's language: its code's template with each argument in its place; nil when the code, its form or an argument is
    /// missing.
    static func render(_ message: ToolMessage, bundle: Bundle = .main) -> String? {
        guard let template = template(message.code, bundle: bundle) else { return nil }
        let language = Locale(identifier: bundle.preferredLocalizations.first ?? "en")
        var text = template
        if template.contains("%#@") {
            // A counted message: the stringsdict's form for the count, in the text's language; the form shows the count as {count}
            guard case .integer(let count)? = message.args["count"] else { return nil }
            text = String(format: template, locale: language, count)
        }
        var failed = false
        text = text.replacing(field) { match -> String in
            let name = String(match.output.1)
            guard let argument = message.args[name], let value = format(name, argument, bundle: bundle, language: language) else { failed = true; return "" }
            return value
        }
        return failed || text.contains(missing) ? nil : text
    }

    /// Why a command stopped, from what it wrote on stderr: its `{"ev": "error"}` line (AETHERNX_JSON_ERRORS=1) in the app's language, else its last
    /// line of text; nil when it wrote nothing.
    static func error(stderr: String, bundle: Bundle = .main) -> String? {
        var said: String?
        for line in stderr.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
            if line.hasPrefix("{"), let data = line.data(using: .utf8),
               let event = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], event["ev"] as? String == "error" {
                return render(event["msg"] as? String ?? line, ToolMessage(json: event["msg_i18n"]), bundle: bundle)
            }
            said = line
        }
        return said
    }

    /// The template of a code in the first table that has it, in the bundle's language.
    static func template(_ code: String, bundle: Bundle = .main) -> String? {
        for table in tables {
            let found = bundle.localizedString(forKey: code, value: missing, table: table)
            if found != missing { return found }
        }
        return nil
    }

    /// An argument as the text shows it: a size by its name (`*_bytes` decimal, `*_ibytes` binary), an integer with the locale's separators, a list
    /// joined as the language joins one, a nested message rendered first.
    static func format(_ name: String, _ argument: ToolArgument, bundle: Bundle, language: Locale) -> String? {
        switch argument {
        case .text(let value): return value
        case .integer(let value):
            if name.hasSuffix("_ibytes") { return Int64(value).formatted(.byteCount(style: .memory)) }
            if name.hasSuffix("_bytes") { return Int64(value).formatted(.byteCount(style: .file)) }
            return value.formatted(.number)
        case .number(let value): return value.formatted(.number)
        case .list(let values): return values.formatted(.list(type: .and, width: .narrow).locale(language))
        case .message(let message): return render(message, bundle: bundle)
        }
    }
}

extension KeyedDecodingContainer {
    /// A text field of the tools' JSON as the person reads it: its message (the `<field>_i18n` key beside it) in the app's language when it renders,
    /// else the English. A message that cannot be read is ignored: the English stays.
    func toolText(_ key: Key, message: Key) throws -> String {
        ToolText.render(try decode(String.self, forKey: key), (try? decodeIfPresent(ToolMessage.self, forKey: message)) ?? nil)
    }

    func toolTextIfPresent(_ key: Key, message: Key) throws -> String? {
        guard let english = try decodeIfPresent(String.self, forKey: key) else { return nil }
        return ToolText.render(english, (try? decodeIfPresent(ToolMessage.self, forKey: message)) ?? nil)
    }
}

/// What a stage of a build, an install, a move or a gather does, as Studio and the companion name it in the person's words
/// (studio/Sources/JobProgress.swift StageGuide, companion LinkText.stage): by the stage's code (`name_i18n`), else, for an older engine or
/// another engine's stage, by the start of its English name.
enum ToolStage: CaseIterable, Sendable {
    case copyBuild, checkCopy, removeOriginal, gatherPackages, checkGameFolders, decompress, buildID, survey, addOnContent, extract, checkFiles, pack,
         rewrite, collectShaders, heapCheck, addressRegions, shaderSplit, translateShaders, pipelines, engine, macApp, ipa, prepareXcode, appBuild,
         sign, install, copyGameFiles

    init?(_ stage: ToolLine) {
        if let code = stage.message?.code, let known = ToolStage(code: code) { self = known }
        else if let known = ToolStage(english: stage.english) { self = known }
        else { return nil }
    }

    init?(code: String) {
        switch code {
        case "move.stage_copy_beside", "move.stage_copy_to": self = .copyBuild
        case "move.stage_check": self = .checkCopy
        case "move.stage_remove": self = .removeOriginal
        case "gather.stage_gather": self = .gatherPackages
        case "gather.stage_check": self = .checkGameFolders
        case "stage.decompress_nsz": self = .decompress
        case "stage.build_id_lookup": self = .buildID
        case "stage.survey_romfs", "stage.survey_modules", "stage.survey_imports": self = .survey
        case "stage.external_dlc", "stage.unpack_dlc", "stage.pack_dlc", "stage.extract_dlc": self = .addOnContent
        case "stage.extract", "stage.unpack": self = .extract
        case "stage.check_files": self = .checkFiles
        case "stage.pack": self = .pack
        case "stage.rewrite": self = .rewrite
        case "stage.nro_capture", "stage.glslc_capture", "stage.ue_shader_decode", "stage.jit_capture", "stage.shader_capture": self = .collectShaders
        case "stage.heap_check": self = .heapCheck
        case "stage.address_regions": self = .addressRegions
        case "stage.shader_split": self = .shaderSplit
        case "stage.mac_shaders", "stage.ios_shaders", "stage.vulkan_shaders", "stage.gl_shaders": self = .translateShaders
        case "stage.pipeline_prebuild", "stage.pipeline_archive": self = .pipelines
        case "stage.mac_host": self = .engine
        case "stage.mac_app": self = .macApp
        case "stage.ipa_pack": self = .ipa
        case "stage.prepare_xcode": self = .prepareXcode
        case "stage.app_build": self = .appBuild
        case "install.stage_sign": self = .sign
        case "install.stage_install": self = .install
        case "install.stage_copy": self = .copyGameFiles
        default: return nil
        }
    }

    /// By the start of the English name, as the scripts named their stages before they gave codes.
    init?(english stage: String) {
        let name = stage.lowercased()
        func starts(_ prefixes: String...) -> Bool { prefixes.contains { name.hasPrefix($0) } }
        if starts("copy the build") { self = .copyBuild }
        else if starts("check the copy") { self = .checkCopy }
        else if starts("remove the original") { self = .removeOriginal }
        else if starts("gather the packages") { self = .gatherPackages }
        else if starts("check every game folder") { self = .checkGameFolders }
        else if starts("decompress") { self = .decompress }
        else if starts("build id lookup") { self = .buildID }
        else if starts("survey") { self = .survey }
        else if name.contains("dlc") { self = .addOnContent }
        else if starts("extract", "unpack") { self = .extract }
        else if starts("check ") { self = .checkFiles }
        else if starts("pack ") { self = .pack }
        else if starts("rewrite") { self = .rewrite }
        else if name.hasSuffix("capture") || starts("ue shader decode") { self = .collectShaders }
        else if starts("heap check") { self = .heapCheck }
        else if starts("address regions") { self = .addressRegions }
        else if starts("shader split") { self = .shaderSplit }
        else if name.hasSuffix(" shaders") { self = .translateShaders }
        else if starts("pipeline") { self = .pipelines }
        else if starts("mac host", "build nx_extract") { self = .engine }
        else if starts("mac app") { self = .macApp }
        else if starts("ipa pack") { self = .ipa }
        else if starts("prepare xcode") { self = .prepareXcode }
        else if starts("app build") { self = .appBuild }
        else if starts("sign for the device") { self = .sign }
        else if starts("install on the device") { self = .install }
        else if starts("copy the game files") { self = .copyGameFiles }
        else { return nil }
    }
}
