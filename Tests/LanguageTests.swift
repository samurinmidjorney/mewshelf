import Foundation
import Testing

/// Испанский, немецкий, французский и сербский: чат понимает их так же, как русский и английский.
struct LanguageTests {
    @Test(arguments: [
        ("es", ["Busca todo sobre tipografía", "Borra la carpeta Viajes", "¿Qué guardé la semana pasada?", "Crea carpeta Recetas", "abre el primer enlace"]),
        ("de", ["Finde alles über Schriften", "Lösche den Ordner Reisen", "Was habe ich letzte Woche gespeichert?", "Ordner Rezepte anlegen", "öffne den ersten Link"]),
        ("fr", ["Trouve tout sur la typographie", "Supprime le dossier Voyages", "Qu’est-ce que j’ai enregistré la semaine dernière ?", "Crée un dossier Recettes", "ouvre le premier lien"]),
        ("sr-Latn", ["Nađi sve o fontovima", "Obriši fasciklu Putovanja", "Šta sam sačuvao prošle nedelje?", "sta imam o dizajnu", "Шта имам о фонтовима и књигама?"]),
        ("en", ["Find everything about fonts", "Delete the folder Travel", "Move Typography into Design", "Rename Home to House", "Quali segnalibri ho salvato la settimana scorsa?"]),
    ]) func answersInTheLanguageOfTheQuestion(language: String, questions: [String]) {
        for q in questions { #expect(AppLanguage.spoken(in: [q]) == language, "\(q)") }
    }

    @Test func namesTheLanguageForTheModel() {
        #expect(AppLanguage.forAnswer(to: ["¿Qué tengo sobre tipografía?"]) == "Spanish" && AppLanguage.forAnswer(to: ["Was habe ich über Schriften?"]) == "German")
        #expect(AppLanguage.forAnswer(to: ["Qu’est-ce que j’ai sur la typographie ?"]) == "French" && AppLanguage.forAnswer(to: ["Šta imam o fontovima?"]) == "Serbian (Latin script)")
        #expect(AppLanguage.forAnswer(to: ["Шта имам о фонтовима и књигама?"]) == "Serbian (Cyrillic script)")
    }

    /// Каждый язык из списка есть в программе, и у каждого своё имя для модели.
    @Test func everyLanguageIsComplete() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent(), codes = AppLanguage.all.map(\.0)
        for file in ["Localizable", "InfoPlist"] {
            let table = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appending(path: "App/Resources/\(file).xcstrings"))) as! [String: Any]
            for (key, entry) in table["strings"] as! [String: [String: Any]] { #expect(Set((entry["localizations"] as? [String: Any] ?? [:]).keys) == Set(codes), "\(key)") }
        }
        #expect(Set(codes.map(AppLanguage.name)).count == codes.count && Set(Bundle.main.object(forInfoDictionaryKey: "CFBundleLocalizations") as? [String] ?? codes) == Set(codes))
    }

    private static let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 15))!
    private static let pairs: [(String, [String])] = [
        ("вчера", ["¿Qué guardé ayer?", "Was habe ich gestern gespeichert?", "Qu’est-ce que j’ai enregistré hier ?", "Šta sam sačuvao juče?"]),
        ("позавчера", ["anteayer", "vorgestern", "avant-hier", "prekjuče"]),
        ("сегодня", ["lo que guardé hoy", "heute gespeichert", "enregistré aujourd’hui", "sačuvano danas"]),
        ("в прошлом месяце", ["¿Qué guardé el mes pasado?", "Was habe ich letzten Monat gespeichert?", "enregistré le mois dernier", "Šta sam sačuvala prošlog meseca?"]),
        ("на прошлой неделе", ["la semana pasada", "letzte Woche", "la semaine dernière", "prošle nedelje"]),
        ("за прошлый год", ["el año pasado", "letztes Jahr", "l’année dernière", "l’an dernier", "prošle godine"]),
        ("за последнюю неделю", ["en la última semana", "la dernière semaine", "u poslednjoj nedelji"]),
        ("за последние 10 дней", ["en los últimos 10 días", "in den letzten 10 Tagen", "les 10 derniers jours", "u poslednjih 10 dana"]),
        ("на этой неделе", ["esta semana", "diese Woche", "cette semaine", "ove nedelje"]),
        ("в этом месяце", ["este mes", "diesen Monat", "ce mois-ci", "ovog meseca"]),
        ("недавно", ["hace poco", "kürzlich", "récemment", "nedavno"]),
        ("летом", ["en verano", "im Sommer", "cet été", "letos"]),
    ]
    @Test func readsTime() {
        for (russian, others) in Self.pairs { for q in others { #expect(TimePhrase.period(in: q, now: Self.now) == TimePhrase.period(in: russian, now: Self.now), "\(q) ≠ \(russian)") } }
        for q in ["en noviembre", "im März", "en février", "u novembru", "in November", "since May", "en mars", "en mayo"] { #expect(TimePhrase.mentionsTime(q), "\(q)") }
    }

    @Test func leavesOtherQuestionsAlone() {
        for q in ["Was ist hier über Schriften?", "Montre mes signets", "Quels signets ont été ajoutés ?", "Mets à jour le site", "Napravi novu fasciklu", "Novedades de diseño", "Maybe something about novels", "How to decide on augmented reality", "Aprender juntos", "Is this an article about type?", "Find avant-garde posters", "What do I have about Mars?", "Mayo recipes", "Zeig die Tags", "Show the last 3 tags"] {
            #expect(TimePhrase.period(in: q) == nil, "\(q)")
            if !q.contains("3") { #expect(!TimePhrase.mentionsTime(q), "\(q)") }
        }
    }

    @Test func findsTheTopic() {
        for q in ["¿Qué guardé el mes pasado?", "¿Qué marcadores tengo de la semana pasada?", "Was habe ich letzte Woche gespeichert?", "Welche Lesezeichen habe ich gestern hinzugefügt?", "Quels signets ai-je ajoutés hier ?", "Qu’est-ce que j’ai enregistré le mois dernier ?", "Šta sam sačuvao prošle nedelje?", "Koje obeleživače sam dodao juče?"] {
            #expect(SearchTools.topic(q).isEmpty, "\(q) → \(SearchTools.topic(q))")
        }
        #expect(SearchTools.topic("What do I have about Mars?") == ["mars"] && SearchTools.topic("Qu’est-ce que j’ai enregistré en mars ?").isEmpty && SearchTools.topic("avant-garde posters") == ["avant-garde", "posters"])
        #expect(SearchTools.topic("¿Qué guardé ayer sobre tipografía?") == ["tipografía"] && SearchTools.topic("Was habe ich gestern über Schriften gespeichert?") == ["schriften"])
        #expect(SearchTools.topic("Qu’est-ce que j’ai enregistré hier sur la typographie ?") == ["typographie"] && SearchTools.topic("Šta sam juče sačuvao o fontovima?") == ["fontovima"])
    }

    @Test func pointsAtTheLastAnswer() {
        func places(_ q: String) -> [Int] { Pointer.places(in: q, count: 3, language: AppLanguage.spoken(in: [q])) }
        for q in ["Cuéntame más del segundo", "Erzähl mir mehr über den zweiten", "Plus de détails sur le deuxième", "Reci mi više o drugom"] { #expect(places(q) == [1], "\(q)") }
        for q in ["abre el último", "öffne den letzten", "ouvre le dernier", "otvori poslednji"] { #expect(places(q) == [2], "\(q)") }
        for q in ["¿Hay algo sobre la Segunda Guerra Mundial?", "Etwas über den Ersten Weltkrieg?", "La première guerre mondiale", "Šta imam o Drugom svetskom ratu?", "link od druga", "¿Qué guardé primero?"] { #expect(places(q).isEmpty, "\(q)") }
        for q in ["ábrelo", "lösche es", "ouvre-le", "otvori ga", "Borra este marcador"] { #expect(Pointer.isOne(q), "\(q)") }
        for q in ["¿Cuánto cuesta en ese sitio?", "Was kostet das dort?", "Quel est le prix sur ce site ?", "Koliko košta na ovom sajtu?"] { #expect(Pointer.goesOn(q), "\(q)") }
        for q in ["¿Qué guardé esta semana?", "Was gibt es über Schriften?", "Qu’est-ce qu’il y a cette semaine ?", "Šta sam sačuvao ove nedelje?", "Move it to London"] where !q.contains("it") { #expect(!Pointer.goesOn(q), "\(q)") }
        for q in ["What do I have about Ella Fitzgerald?", "Taj Mahal photos", "How a star dies", "Who is PETA?"] { #expect(!Pointer.goesOn(q) && Pointer.places(in: q, count: 5, language: "en").isEmpty, "\(q)") }
        for q in ["¿Qué más hay sobre fuentes?", "Was noch über Schriften?", "Quoi d’autre sur les polices ?", "Šta još imam o fontovima?"] { #expect(Pointer.leaves(q), "\(q)") }
    }

    @Test func tellsQuestionsFromRequests() {
        for q in ["¿Cómo borro una carpeta?", "Wie lösche ich einen Ordner?", "Comment supprimer un dossier ?", "Kako da obrišem fasciklu?"] { #expect(ChatKind.deleteFolder.settled(in: q) == .answer, "\(q)") }
        for q in ["Borra la carpeta Viajes", "¿Puedes borrar la carpeta Viajes?", "Lösche den Ordner Reisen", "Supprime le dossier Voyages", "Est-ce que tu peux supprimer le dossier Voyages ?", "Obriši fasciklu Putovanja"] { #expect(ChatKind.deleteFolder.settled(in: q) == .deleteFolder, "\(q)") }
        for q in ["Mueve todos los artículos a Viajes", "Verschiebe alles über Schriften nach Design", "Déplace tous les liens dans Design", "Premesti sve o fontovima u Dizajn"] { #expect(ChatKind.moveFolder.settled(in: q) == .sortBookmarks, "\(q)") }
        for q in ["Mueve la carpeta Icons a Home", "Mueve todas las carpetas a Home", "Verschiebe alle Ordner nach Home", "Déplace tous les dossiers dans Home", "Premesti sve fascikle u Home", "Move the folder Todo into Work"] { #expect(ChatKind.moveFolder.settled(in: q) == .moveFolder, "\(q)") }
        for q in ["Ábrelo", "Abre el primero", "Öffne die Seite", "Ouvre le premier", "Otvori prvi"] { #expect(ChatKind.openSites.settled(in: q) == .openSites, "\(q)") }
        for q in ["Copia los enlaces", "Kopiere die Links", "Copie les liens", "Kopiraj linkove"] { #expect(ChatKind.copyLinks.settled(in: q) == .copyLinks, "\(q)") }
        for q in ["Muéstrame lo no leído", "Zeig mir Ungelesenes", "Montre-moi les non lus", "Prikaži nepročitano"] { #expect(ChatKind.markRead.settled(in: q) == .answer, "\(q)") }
        #expect(Material.asked(in: "Muestra las imágenes del sitio") == [.image] && Material.asked(in: "Gib mir den Link zum Herunterladen") == [.link, .file] && Material.asked(in: "Y a-t-il une vidéo ?") == [.video] && Material.asked(in: "Pošalji slike") == [.image])
    }

    /// Удаляют только после ясного «да». Неясный ответ за согласие не принимаем.
    @Test func readsConsent() {
        for yes in ["Sí", "sí, por favor", "vale", "Ja", "Ja, bitte", "löschen", "Oui", "d’accord", "Vas-y", "Da", "Da, obriši", "Važi"] { #expect(ChatText.consent(yes) == true, "\(yes)") }
        for no in ["No", "No, gracias", "Nein", "nein, danke", "Non", "Non merci", "Annule", "Ne", "Nemoj", "Otkaži"] { #expect(ChatText.consent(no) == false, "\(no)") }
        for other in ["Sí, pero sin subcarpetas", "Ja, aber ohne Unterordner", "Oui, mais pas celui-ci", "Da, ali bez podfascikli", "No sé", "Je ne sais pas", "Ne znam", "Vielleicht"] { #expect(ChatText.consent(other) == nil, "\(other)") }
        for empty in ["Crea una carpeta", "Crea una nueva carpeta con subcarpetas, por favor", "Erstelle bitte einen neuen Ordner", "Crée un nouveau dossier s’il te plaît", "Napravi mi novu fasciklu"] { #expect(!ChatText.namesSomething(empty), "\(empty)") }
        for named in ["Crea una carpeta Recetas", "Erstelle einen Ordner Rezepte", "Crée un dossier Recettes", "Napravi fasciklu Recepti", "Create a folder Novels", "Create a folder Neuroscience"] { #expect(ChatText.namesSomething(named), "\(named)") }
        #expect(ChatText.newName("de otra forma", in: "Renombra la carpeta Code de otra forma por favor") == nil && ChatText.newName("Casa", in: "Renombra la carpeta Home a Casa") == "Casa")
    }

    /// Диктовать можно на любом языке программы, и для каждого скачивается только его модель.
    @Test func dictationKnowsEveryLanguage() {
        for (app, _) in AppLanguage.all {
            let spoken = SpeechText.spoken(system: [], keyboards: [], app: app)
            #expect(spoken.count == 1 && app.hasPrefix(spoken[0]), "\(app)")
            #expect(SpeechFiles.needed(for: spoken).count == 3, "\(app)")
        }
        #expect(SpeechFiles.needed(for: ["de", "fr"]) == [SpeechFiles.germanFrench, SpeechFiles.pauses, SpeechFiles.languages])
        #expect(SpeechFiles.needed(for: ["ru", "sr-Latn", "en"]).prefix(2) == [SpeechFiles.main, SpeechFiles.serbian])
        // Испанская модель знает и английский, поэтому вторая не нужна, пока человек не говорит по-русски или по-украински.
        #expect(SpeechFiles.needed(for: ["en", "es"]).count == 3 && SpeechFiles.needed(for: ["es", "en", "uk"]).prefix(2) == [SpeechFiles.spanish, SpeechFiles.main])
    }
}
