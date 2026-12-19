import Foundation

/// What a row of the System report is, and what deleting it does.
struct ItemInfo: Equatable {
    let what: String
    let ifDeleted: String
}

/// The texts behind the ⓘ next to each cache folder and each Docker kind.
/// Foundation only and the language passed in, so build.sh can test it on its own.
enum DiskInfo {
    private struct Known {
        /// Folder names, lowercased: equal, or a prefix followed by "." or "-".
        let names: [String]
        let it: String, en: String
        var deletedIt: String? = nil, deletedEn: String? = nil
    }

    private static let redownloadIt = "Si riscarica quando serve: ci vogliono rete e tempo"
    private static let redownloadEn = "Downloaded again when needed: it takes network and time"

    /// Apps and tools often found in the cache folders.
    private static let known: [Known] = [
        Known(names: ["com.apple.safari"], it: "Cache di Safari: pagine, immagini e script dei siti visitati", en: "Safari's cache: pages, images and scripts of the sites you visited"),
        Known(names: ["google", "com.google.chrome"], it: "Cache di Google Chrome e delle app Google: pagine e file dei siti visitati", en: "Cache of Google Chrome and Google apps: pages and files of the sites you visited"),
        Known(names: ["firefox", "mozilla", "org.mozilla.firefox"], it: "Cache di Firefox: pagine e file dei siti visitati", en: "Firefox's cache: pages and files of the sites you visited"),
        Known(names: ["com.spotify.client"], it: "Brani di Spotify ascoltati in streaming, tenuti per riascoltarli senza riscaricarli", en: "Spotify tracks you streamed, kept to play them again without downloading"),
        Known(names: ["homebrew"], it: "Pacchetti scaricati da Homebrew per installare e aggiornare programmi (come brew cleanup)", en: "Packages Homebrew downloaded to install and update programs (like brew cleanup)",
              deletedIt: "Nessun effetto sui programmi installati; " + redownloadIt.lowercased(), deletedEn: "No effect on installed programs; " + redownloadEn.lowercased()),
        Known(names: ["pip"], it: "Pacchetti Python scaricati da pip", en: "Python packages pip downloaded", deletedIt: redownloadIt, deletedEn: redownloadEn),
        Known(names: ["uv"], it: "Pacchetti Python scaricati da uv", en: "Python packages uv downloaded", deletedIt: redownloadIt, deletedEn: redownloadEn),
        Known(names: ["yarn"], it: "Pacchetti JavaScript scaricati da Yarn", en: "JavaScript packages Yarn downloaded", deletedIt: redownloadIt, deletedEn: redownloadEn),
        Known(names: ["pnpm"], it: "Pacchetti JavaScript scaricati da pnpm", en: "JavaScript packages pnpm downloaded", deletedIt: redownloadIt, deletedEn: redownloadEn),
        Known(names: ["cocoapods"], it: "Librerie iOS e macOS scaricate da CocoaPods", en: "iOS and macOS libraries CocoaPods downloaded", deletedIt: redownloadIt, deletedEn: redownloadEn),
        Known(names: ["org.swift.swiftpm"], it: "Pacchetti Swift scaricati da Swift Package Manager", en: "Swift packages Swift Package Manager downloaded", deletedIt: redownloadIt, deletedEn: redownloadEn),
        Known(names: ["go-build"], it: "File compilati da Go, per rifare le build più in fretta", en: "Files Go compiled, to build faster next time",
              deletedIt: "La prossima build Go sarà più lenta", deletedEn: "The next Go build will be slower"),
        Known(names: ["node-gyp"], it: "Intestazioni di Node.js usate per compilare moduli nativi", en: "Node.js headers used to compile native modules", deletedIt: redownloadIt, deletedEn: redownloadEn),
        Known(names: ["typescript"], it: "Tipi scaricati dall'editor per TypeScript e JavaScript", en: "Types the editor downloaded for TypeScript and JavaScript", deletedIt: redownloadIt, deletedEn: redownloadEn),
        Known(names: ["ms-playwright", "puppeteer", "selenium"], it: "Browser scaricati per i test automatici (Playwright, Puppeteer, Selenium)", en: "Browsers downloaded for automated tests (Playwright, Puppeteer, Selenium)",
              deletedIt: "I test li riscaricano alla prossima esecuzione: possono pesare centinaia di MB", deletedEn: "Tests download them again on the next run: they can take hundreds of MB"),
        Known(names: ["huggingface", "torch"], it: "Modelli di intelligenza artificiale scaricati (Hugging Face, PyTorch)", en: "AI models downloaded (Hugging Face, PyTorch)",
              deletedIt: "I modelli vanno riscaricati alla prossima esecuzione: spesso pesano diversi GB", deletedEn: "Models are downloaded again on the next run: often several GB"),
        Known(names: ["pre-commit"], it: "Ambienti degli hook di pre-commit dei tuoi repository", en: "Environments of your repositories' pre-commit hooks",
              deletedIt: "pre-commit li ricrea al prossimo commit, che sarà più lento", deletedEn: "pre-commit rebuilds them on the next commit, which will be slower"),
        Known(names: ["jetbrains"], it: "Indici e cache degli IDE JetBrains (IntelliJ, PyCharm, WebStorm…)", en: "Indexes and caches of JetBrains IDEs (IntelliJ, PyCharm, WebStorm…)",
              deletedIt: "L'IDE reindicizza i progetti alla prossima apertura", deletedEn: "The IDE indexes your projects again next time it opens"),
        Known(names: ["com.microsoft.vscode", "vscode"], it: "Cache di Visual Studio Code: estensioni scaricate e dati delle finestre", en: "Visual Studio Code's cache: downloaded extensions and window data"),
        Known(names: ["com.apple.dt.xcode"], it: "Cache di Xcode: documentazione, indici e download", en: "Xcode's cache: documentation, indexes and downloads"),
        Known(names: ["com.docker.docker"], it: "Cache dell'app Docker Desktop, non delle immagini (quelle sono nella scheda Docker)", en: "The Docker Desktop app's cache, not the images (those are in the Docker tab)"),
        Known(names: ["com.tinyspeck.slackmacgap", "slack"], it: "Cache di Slack: immagini e file dei messaggi", en: "Slack's cache: images and files of messages"),
        Known(names: ["com.microsoft.teams", "com.microsoft.teams2"], it: "Cache di Microsoft Teams: immagini, file e dati delle chat", en: "Microsoft Teams' cache: images, files and chat data"),
        Known(names: ["com.apple.python"], it: "File Python precompilati dagli script del sistema", en: "Python files precompiled for system scripts"),
        Known(names: ["claude-cli-nodejs", "claude"], it: "Cache di Claude: log e dati delle sessioni", en: "Claude's cache: logs and session data"),
    ]

    private static func match(_ name: String) -> Known? {
        let lower = name.lowercased()
        return known.first { entry in entry.names.contains { lower == $0 || lower.hasPrefix($0 + ".") || lower.hasPrefix($0 + "-") } }
    }

    /// "com.example.FooBar" → "FooBar"; any other name stays as it is.
    private static func appName(_ name: String) -> String {
        let parts = name.split(separator: ".")
        return parts.count >= 3 ? String(parts.last!) : name
    }

    /// A folder of the cache report, by its path relative to the home.
    static func cache(_ relative: String, italian: Bool) -> ItemInfo {
        func t(_ it: String, _ en: String) -> String { italian ? it : en }
        let parts = relative.split(separator: "/").map(String.init)
        let name = parts.last ?? relative
        let rebuilt = t("Si ricrea da sola: la prima volta l'app può essere più lenta", "Rebuilt by itself: the app may be slower the first time")
        let downloaded = t(redownloadIt, redownloadEn)
        func known(_ fallback: String, _ deleted: String) -> ItemInfo {
            guard let found = match(name) else { return ItemInfo(what: fallback, ifDeleted: deleted) }
            return ItemInfo(what: t(found.it, found.en), ifDeleted: italian ? found.deletedIt ?? deleted : found.deletedEn ?? deleted)
        }
        switch parts.dropLast().joined(separator: "/") {
        case "Library/Caches":
            return known(t("Cache dell'app \(appName(name)): file che scarica o genera per andare più veloce",
                           "Cache of the app \(appName(name)): files it downloads or makes to run faster"), rebuilt)
        case "Library/Logs":
            return ItemInfo(what: t("Registri (log) di \(appName(name)): servono solo a capire un errore",
                                    "Logs of \(appName(name)): only useful to understand an error"),
                            ifDeleted: t("Nessun effetto sulle app: si perde solo la storia degli errori",
                                         "No effect on apps: only the history of errors is lost"))
        case "Library/Developer/Xcode/DerivedData":
            let project = name.contains("-") ? String(name[..<name.lastIndex(of: "-")!]) : name
            return ItemInfo(what: name == "ModuleCache.noindex"
                                ? t("Moduli precompilati che Xcode condivide fra i progetti", "Precompiled modules Xcode shares between projects")
                                : t("Build e indice di Xcode per il progetto \(project)", "Xcode's build and index for the project \(project)"),
                            ifDeleted: t("Xcode lo ricrea: la prossima build e l'indicizzazione saranno più lente",
                                         "Xcode rebuilds it: the next build and indexing will be slower"))
        case "Library/Developer/CoreSimulator/Caches":
            return ItemInfo(what: t("Cache dei simulatori iOS di Xcode", "Cache of Xcode's iOS simulators"),
                            ifDeleted: t("I simulatori la ricreano: il primo avvio sarà più lento", "The simulators rebuild it: the first launch will be slower"))
        case ".cache":
            return known(t("Cache di \(name), uno strumento da riga di comando", "Cache of \(name), a command-line tool"), rebuilt)
        case ".npm/_cacache":
            return ItemInfo(what: t("Pacchetti JavaScript scaricati da npm (\(name))", "JavaScript packages npm downloaded (\(name))"), ifDeleted: downloaded)
        case ".gradle/caches":
            return ItemInfo(what: t("Dipendenze e build di Gradle, per progetti Android e Java", "Gradle's dependencies and builds, for Android and Java projects"), ifDeleted: downloaded)
        case ".nuget/packages":
            return ItemInfo(what: t("Pacchetto .NET \(name) scaricato da NuGet", "The .NET package \(name), downloaded by NuGet"), ifDeleted: downloaded)
        case ".m2/repository":
            return ItemInfo(what: t("Librerie Java del gruppo \(name) scaricate da Maven", "Java libraries of the group \(name), downloaded by Maven"), ifDeleted: downloaded)
        default:
            return known(t("Cache di \(appName(name))", "Cache of \(appName(name))"), rebuilt)
        }
    }

    /// A row of the Docker tab, by the Type column of `docker system df`.
    static func docker(_ kind: String, italian: Bool) -> ItemInfo {
        func t(_ it: String, _ en: String) -> String { italian ? it : en }
        switch kind {
        case "Images":
            return ItemInfo(what: t("I modelli da cui partono i container: sistema operativo, programmi e file della tua app. Si libera lo spazio di quelle che nessun container usa",
                                    "The templates containers start from: operating system, programs and your app's files. The space freed is that of the ones no container uses"),
                            ifDeleted: t("Docker le riscarica (docker pull) o le ricostruisce (docker build) quando servono",
                                         "Docker downloads them again (docker pull) or rebuilds them (docker build) when needed"))
        case "Containers":
            return ItemInfo(what: t("Container fermi: programmi partiti da un'immagine e terminati, con i file che hanno scritto. Quelli in esecuzione non si toccano",
                                    "Stopped containers: programs started from an image that have exited, with the files they wrote. Running ones are left alone"),
                            ifDeleted: t("Si perdono i file scritti dentro quei container; vanno prima di immagini e volumi che usano",
                                         "The files written inside those containers are lost; they go before the images and volumes they use"))
        case "Local Volumes":
            return ItemInfo(what: t("Dati che i container salvano fuori dall'immagine: database, upload, configurazioni. Si libera lo spazio di quelli che nessun container usa",
                                    "Data containers keep outside the image: databases, uploads, settings. The space freed is that of the ones no container uses"),
                            ifDeleted: t("Quei dati sono persi per sempre: controlla che non ti servano", "That data is gone for good: check you do not need it"))
        case "Build Cache":
            return ItemInfo(what: t("I passaggi intermedi delle docker build, per rifarle più in fretta",
                                    "The intermediate steps of docker build, to run it faster next time"),
                            ifDeleted: t("Nessun dato perso: la prossima build sarà più lenta", "No data lost: the next build will be slower"))
        default:
            return ItemInfo(what: kind, ifDeleted: "")
        }
    }
}
