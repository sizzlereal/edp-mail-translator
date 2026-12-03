import Cocoa
import ServiceManagement

// `MailTranslator --detect "text"` prints the detected language (for testing).
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--detect" {
    let d = LanguageDetector.detect(subject: "", body: CommandLine.arguments[2])
    print(d.map { "\($0.language.rawValue) (\($0.name))" } ?? "english/none")
    exit(0)
}

// `MailTranslator --html file.eml` prints the cleaned HTML the drawer would translate.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--html" {
    let raw = (try? String(contentsOfFile: CommandLine.arguments[2], encoding: .utf8))
        ?? (try? String(contentsOfFile: CommandLine.arguments[2], encoding: .isoLatin1)) ?? ""
    print(MIME.html(fromSource: raw).map(HTMLPrep.clean) ?? "NO HTML PART")
    exit(0)
}

// `MailTranslator --login on|off` registers/unregisters Open at Login, then exits.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--login" {
    do {
        if CommandLine.arguments[2] == "on" { try SMAppService.mainApp.register() }
        else { try SMAppService.mainApp.unregister() }
        print("login item: \(SMAppService.mainApp.status == .enabled ? "enabled" : "disabled")")
    } catch { print("failed: \(error.localizedDescription)"); exit(1) }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
