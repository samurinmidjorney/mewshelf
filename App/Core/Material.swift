import Foundation

/// То, что есть на странице кроме текста: ссылки, картинки, видео, файлы и команды для терминала.
struct Material: Codable, Hashable, Identifiable {
    enum Kind: String, Codable, CaseIterable { case link, image, video, file, command }
    var kind: Kind
    /// Название. У команды это сама команда.
    var title: String
    /// Адрес. У команды его нет.
    var url = ""
    /// Другая страница того же сайта, если нашлось не на самой закладке.
    var page: String?
    var id: String { "\(kind.rawValue) \(url) \(url.isEmpty ? title : "")" }

    /// Из ответа страницы: вид, название, адрес. Чужому тексту не доверяем: только обычные адреса и короткие названия.
    init?(_ parts: [String], page: String? = nil) {
        guard parts.count == 3, let kind = Kind(rawValue: parts[0]) else { return nil }
        let title = parts[1].split(whereSeparator: \.isWhitespace).joined(separator: " ")
        (self.kind, self.page) = (kind, page)
        if kind == .command {
            guard title.count > 3 else { return nil }
            self.title = String(title.prefix(300))
            return
        }
        guard let url = URLTools.normalize(parts[2]), url.count < 2000 else { return nil }
        (self.title, self.url) = (String((title.isEmpty ? URLTools.host(url) : title).prefix(120)), url)
    }

    init(kind: Kind, title: String, url: String = "") { (self.kind, self.title, self.url) = (kind, title, url) }

    private static let forms: [(Kind, String)] = [
        (.link, #"ссылк|ссылок|адрес|линк|посиланн|link|\burls?\b|address|链接|网址|(?<!\p{L})(?:где|де|where|d[oó]nde|wo|où|gde|liens?)(?!\p{L})|哪里|enlace|vínculo|direcci[oó]n|adres|verknüpfung"#),
        (.image, #"картин|изображен|фот(?:о|к)|скрин|иллюстрац|логотип|зображенн|світлин|image|picture|photo|screenshot|logo|图片|照片|截图|图像|im[aá]gen|\bfoto|captura|ilustraci|\bbild|abbildung|\bslik"#),
        (.video, #"виде[оа]|ролик|трейлер|відео|v[ií]d[eé]o|trailer|视频|tráiler|bande-annonce"#),
        (.file, #"файл|скача|загруз|архив|архів|завантаж|\bpdf\b|\bdmg\b|\bzip\b|download|\bfiles?\b|installer|文件|下载|archivo|fichero|descarg|\bdatei|herunterlad|fichier|télécharg|\bfajl|datotek|preuzm|preuzim"#),
        (.command, #"команд|установ|устанавл|инстал|інстал|встанов|comm?and|install|命令|安装|instal|befehl|\bkomand"#),
    ]

    private static func has(_ pattern: String, _ text: String) -> Bool { text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }

    /// Что просят показать: «найди ссылку на установку» — ссылку и команду. Пусто, если просят просто ответить.
    static func asked(in question: String) -> Set<Kind> { Set(forms.filter { has($0.1, question) }.map(\.0)) }

    /// «Дай ссылку на него»: нужна сама закладка, а не ссылки с её страницы.
    static func isPageItself(_ question: String) -> Bool {
        asked(in: question) == [.link] && topic(question).isEmpty && !has(#"(?<!\p{L})(?:ссылки|ссылок|адреса|links|urls|addresses|enlaces|vínculos|direcciones|adressen|liens|adresses|linkov[ei]|adrese)(?!\p{L})|所有|哪些"#, question)
    }

    private static let polite = #"^(найди|покаж|пришл|скин|дай|есть|можеш|нужн|сайт|страниц|этом|этот|знайд|надішл|потрібн|сторінц|find|show|send|give|need|please|дать|отправ|кинь|github|gitlab|перв|втор|трет|четв|последн|перш|друг|останн|first|second|third|last|from|this|that|site|page|there"#
        + #"|busca|muéstr|muestr|envía|manda(?:me)?$|dame$|pása|puede|necesit|sitio|página|est[ea]$|primer|segund|tercer|últim|zeig|schick|gib(?:t|st)?$|kannst$|brauch|webs(?:ite|eite)|seite|diese|erste|zweite|dritte|letzte|bitte$"#
        + #"|trouv|montr|envoi|donne|peux$|besoin$|cette$|premi[eè]r|deuxi|troisi|derni[eè]r|na[đd]i$|nadji$|prona[đd]|poka[žz]i|prika[žz]i|po[šs]alji|daj$|ima[šs]?$|mo[žz]e[šs]?$|treba$|sajt|stranic|ovom$|ovaj$|prv[aeiou]|drug[iu]$|tre[ćc]|poslednj)"#

    /// Чего именно ищут: «ссылку на установку» → «установк». Сами слова «ссылка» и «картинка» не помогают.
    static func topic(_ question: String) -> [String] {
        SearchTools.topic(Pointer.withoutPointing(question)).filter { word in !has(polite, word) && !forms.contains { $0.0 != .command && has($0.1, word) } }
    }

    /// Насколько материал подходит под слова. Название говорит больше, чем адрес.
    private func score(_ words: [String]) -> Int {
        words.reduce(0) { sum, word in
            let find: (String) -> Bool = { $0.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
            return sum + (find(title) ? 3 : 0) + (url.isEmpty ? 0 : find(URL(string: url)?.path() ?? "") ? 2 : 0)
        }
    }

    /// Подходящие виды, лучшие впереди. С ними модель и отвечает.
    static func ranked(_ all: [Material], _ kinds: Set<Kind>, _ words: [String], limit: Int) -> [Material] {
        var seen = Set<String>()
        let stems = stems(words)
        return Array(all.filter { kinds.contains($0.kind) && seen.insert($0.id).inserted }.enumerated()
            .map { ($1.score(stems), $0, $1) }.sorted { ($1.0, $0.1) < ($0.0, $1.1) }.prefix(limit).map(\.2))
    }

    /// Что показать, если модель сама ничего не выбрала. Картинки и команды можно и без темы: «покажи картинки с него».
    static func best(_ ranked: [Material], topic: [String], words: [String]) -> [Material] {
        // Ссылок на странице много, поэтому для них годятся только слова самого вопроса.
        let all = stems(topic + words), own = stems(topic), fit = ranked.filter { $0.score($0.kind == .link ? own : all) > 0 }
        if !fit.isEmpty { return Array(fit.prefix(3)) }
        return topic.isEmpty ? Array(ranked.filter { $0.kind != .link }.prefix(6)) : ranked.filter { $0.kind == .command }.prefix(2).map { $0 }
    }

    private static func stems(_ words: [String]) -> [String] { Array(Set(words.flatMap(SearchTools.words).filter { $0.count > 2 || SearchTools.isSolid($0) })) }
}
