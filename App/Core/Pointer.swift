import Foundation

/// К чему относится вопрос: к прошлому ответу или ко всей библиотеке. «А подробнее про вторую?» — какая по счёту закладка из прошлого ответа нужна. Небольшие модели считают плохо, поэтому считаем сами.
enum Pointer {
    private static let forms: [(Int, String)] = [
        (0, #"перв(?:ую|ая|ой|ый|ое|ого|ом)|перш(?:у|а|ої|ий|е|ого)|first|第一|primer[oa]?|erste[nrsm]?|premi(?:er|ère|ere)|prv(?:i|a|u|o|e|oj|og|om)"#),
        (1, #"втор(?:ую|ая|ой|ое|ого|ом)|second|第二|segund[oa]|zweite[nrsm]?|deuxi[eè]me|seconde|drug(?:i|u|o|e|oj|og|om)|(?<!od )druga"#),
        (2, #"треть(?:ю|я|ей|е|его|ем)|третий|трет(?:ю|я|ьої|ій|є)|third|第三|tercer[oa]?|dritte[nrsm]?|troisi[eè]me|tre[ćc](?:i|a|u|e|oj|eg|em)"#),
        (3, #"четв[её]рт(?:ую|ая|ой|ый|ое|у|а|ої|ий|е)|fourth|第四|cuart[oa]|vierte[nrsm]?|quatri[eè]me|[čc]etvrt(?:i|a|u|o|e|oj|og|om)"#),
        (4, #"п['’ʼ]?ят(?:ую|ая|ой|ый|ое|у|а|ої|ий|е)|fifth|第五|quint[oa]|fünfte[nrsm]?|cinqui[eè]me|pet(?:i|u|o|oj|og|om)|(?-i:peta)"#),
        (-1, #"последн(?:юю|ей)|останн(?:ю|ьої)|the last one|最后一个|el último|la última|letzte[nrsm]?|(?:le|la) derni[eè]re?|poslednj(?:i|a|u|e|oj|eg|em)"#),
    ]
    /// После числа фраза кончается или идёт слово о самой закладке. «Вторая мировая» — это уже тема.
    private static let after = #"(?=\s*(?:$|[?!.,;:)»？。，]|(?:и|или|й|та|або|чи|and|or|из|із|з|of|one|y|o|de|del|und|oder|von|et|ou|du|ili|od|sa|i(?= (?:prv|drug|tre|[čc]etv|pet|posl)))(?!\p{L})|[个個条篇]|(?:закладк|ссылк|посилан|страниц|сторінк|стать|статт|сайт|link|bookmark|page|site|article|marcador|enlace|sitio|p[áa]gina|art[íi]culo|lesezeichen|seite|artikel|signet|lien|obeležava|obeleziva|stranic|član|clan|sajt)))"#

    private static func has(_ pattern: String, _ text: String) -> Bool { text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }

    /// «На этой неделе» и «this month» говорят о времени, а не о прошлом ответе.
    private static let times = #"(?<!\p{L})(?:эт|ц)\p{L}{1,3}\s+(?:недел|месяц|год|дн|день|выходн|лет|утр|вечер|зим|весн|осен|тижн|місяц|рок|рік|літ)\p{L}*|\bth(?:is|ese|at)\s+(?:week|month|year|day|morning|evening|weekend|summer|winter|spring|autumn|fall)\w*|这(?:个)?(?:月|周|星期|年|天)"#
        + #"|\bes[ts]?[ea]s?\s+(?:semana|mes|año|día|mañana|tarde|noche|fin de semana|verano|invierno|primavera|otoño)s?|\bdiese[nrms]?\s+(?:woche|monat|jahr|tag|morgen|abend|sommer|winter|frühling|herbst)\p{L}*"#
        + #"|\bce(?:s|tte|t)?\s+(?:semaine|mois|année|jour|matin|soir|week-end|été|hiver|printemps|automne)s?|\bov(?:e|og|aj|a|u|i|ih)\s+(?:nedelj|sedmic|mesec|godin|dan|jutr|ve[čc]er|vikend|zim|let|prole|jesen)\p{L}*"#
    private static let words = [
        #"он|она|оно|они|его|е[её]|их|ему|ей|ими?|н[её]м|ней|них|нему|ним|него|не[её]|ними|эт(?:от|а|о|и|ом|ой|ого|их|им|у)|там|тут|здесь|оттуда|отсюда|(?:по)?подробн\p{L}*"#,
        #"він|вона|воно|вони|його|її|їх|йому|їй|ньому|ній|нього|неї|цей|ця|це|цю|ці|цьому|цій|цього|цих|звідти|звідси|(?:до|де)кладніш\p{L}*|детальніш\p{L}*"#,
        #"it|its|it['’]s|they|them|their|these|those|this|that (?:site|page|one|link|app|tool|project|article)|(?:on|in|from) there|more details?|tell me more"#,
        #"él|(?-i:ella|ellos|ellas)|allí|ahí|es[aeo]s?|est[aeo]s?|aquel(?:la|lo)?s?|más detalles?|(?:dime|cuéntame) más|(?:[aá]bre|b[oó]rra|elim[ií]na|gu[aá]rda|c[oó]pia|mu[eé]ve)(?:me)?l[oa]s?"#,
        #"ihn|ihm|ihnen|davon|dazu|darauf|darin|darüber|dort|diese[nrsm]?|dies(?= (?:ist|hier|da)\b)|mehr (?:details?|infos?)|genauer|ausführlicher|erzähl mir mehr"#,
        #"ceci|cela|ça|celui-(?:ci|là)|celle-(?:ci|là)|ceux-ci|celles-ci|lui|là-dessus|là-bas|dedans|ce(?:tte|t)? (?:site|page|signet|lien|article|outil|projet|appli)|plus de détails?|en détail|dis-m['’]en plus"#,
        #"njega|njemu|nju|njoj|njih|njima|njim|ovaj|ova|ovo|ovog|ovoj|ovom|ovu|ovih|ovim|(?-i:taj|tog|toj)|tamo|ovde|odatle|detaljnije|više detalja|o tome"#,
    ].map { "(?<!\\p{L})(?:\($0))(?!\\p{L})" }.joined(separator: "|") + "|它|这(?:个|些|里|是|网站|页)|那(?:个|些|里)|该(?:网站|页面|项目)|详细"

    /// Вопрос без слов «там», «его» и «на этом сайте»: остаётся то, что ищут.
    static func withoutPointing(_ question: String) -> String { question.replacingOccurrences(of: words, with: " ", options: [.regularExpression, .caseInsensitive]) }

    /// «Открой его», «delete it»: речь об одной закладке.
    static func isOne(_ question: String) -> Bool {
        has(#"(?<!\p{L})(?:он|она|оно|его|е[её]|ему|ей|н[её]м|ней|нему|него|не[её]|эт(?:от|а|о|у|ом|ой|ого|ому)|він|вона|воно|його|її|йому|їй|ньому|нього|неї|ц(?:ей|я|е|ю|ьому|ього|ій)|it|its|this|that"#
            + #"|él|(?-i:ella)|est[aeo]|es[aeo]|(?:[aá]bre|b[oó]rra|elim[ií]na|gu[aá]rda|c[oó]pia|mu[eé]ve)(?:me)?l[oa]|ihn|ihm|diese[nrsm]?|dies(?= (?:ist|hier|da)\b)|(?:öffne|lösche|kopiere|speichere|verschiebe) (?:es|sie|das)|ceci|cela|ça|celui-ci|celle-ci|ce(?:tte|t)? (?:site|page|signet|lien|article)|(?:ouvre|supprime|copie|enregistre|déplace)-l[ea]"#
            + #"|njega|njemu|nju|njoj|ovaj|ovo|ovu|ovom|ovoj|(?:otvori|obri[šs]i|izbri[šs]i|sa[čc]uvaj|kopiraj|premesti) (?:ga|je|to))(?!\p{L})|它|这个|这篇|那个"#,
            question.replacingOccurrences(of: times, with: " ", options: [.regularExpression, .caseInsensitive]))
    }

    /// Вопрос держится за прошлый ответ: «что это за сайт?», «найди на нём цену».
    static func goesOn(_ question: String) -> Bool { has(words, question.replacingOccurrences(of: times, with: " ", options: [.regularExpression, .caseInsensitive])) }

    /// Спрашивают о других закладках: «что ещё есть про шрифты?», «есть похожие?», «что у меня про это?».
    static func leaves(_ question: String) -> Bool {
        let rest = question.replacingOccurrences(of: #"(?<!\p{L})(?:эт|ц)\p{L}{1,3}\s+(?:закладк|посиланн|ссылк)\p{L}*|\bth(?:is|ese|at)\s+(?:bookmark|link)s?|\bes[ts]?[aeo]s?\s+(?:marcador|enlace)(?:es|s)?|\bdiese[nrsm]?\s+(?:lesezeichen|links?)|\bce(?:s|t|tte)?\s+(?:signet|lien)s?|\bov(?:aj|og|om|i|e|ih)\s+(?:obele[žz]iva[čc]|link)\p{L}*"#, with: " ", options: [.regularExpression, .caseInsensitive])
        return has(#"(?<!\p{L})(?:(?:что|какие|есть|кто|що|які|є)(?:-то)?\s+(?:ещ[её]|ще)|(?:ещ[её]|ще)\s+(?:что|какие|есть|закладк|сайт|стать|що|які|є)\p{L}*|други(?:е|х)|остальн\p{L}*|кроме|похож\p{L}*|аналог\p{L}*|у меня|у мене|мо(?:и|их|їх|ї)|закладк\p{L}*|закладок|библиотек\p{L}*|бібліотек\p{L}*|інш(?:і|их)|крім|схож\p{L}*|подібн\p{L}*|others?|(?:what|anything|something) else|similar|besides|alternatives?|my|bookmarks?|library"#
            + #"|(?:qué|hay|cuáles) más|otr[oa]s?|demás|excepto|parecid[oa]s?|similar(?:es)?|alternativ[ae]s?|mis|marcador(?:es)?|biblioteca|was noch|noch (?:etwas|andere|was)|ander(?:e[nrs]?)|außer|ähnlich\p{L}*|alternativen|meine[nrsm]?|lesezeichen|bibliothek"#
            + #"|quoi d['’]autre|autres?|sauf|similaires?|semblables?|mes|mon|signets?|bibliothèque|[šs]ta jo[šs]|jo[šs] (?:ne[šs]to|[šs]ta|nek[ie])|drug(?:e|ih)|ostal\p{L}*|osim|sli[čc]n\p{L}*|moj(?:i|e|ih)|kod mene|obele[žz]iva[čc]\p{L}*|bibliotek\p{L}*)(?!\p{L})|其他|别的|类似|除了|我的|书签|收藏"#, rest)
    }

    /// Как закладку называют коротко: имя сайта, начало названия или имя проекта на GitHub.
    static func names(of b: Bookmark) -> [String] {
        let labels = b.host.split(separator: "."), path = (URL(string: b.url)?.path() ?? "").split(separator: "/")
        let start = b.title.replacingOccurrences(of: #"\s*(?: [-–—|·]|:|,|\.\s).*$"#, with: "", options: .regularExpression)
        var names = [start.split(separator: " ").count <= 3 ? start : ""]
        if URLTools.isShared(b.host) { if path.count > 1 { names.append(String(path[path.count - 1])) } } else if labels.count > 1 { names.append(String(labels[labels.count - 2])) }
        // «GitHub — …» в начале названия говорит о площадке, а не о странице.
        return names.filter { name in name.count > 3 && !(URLTools.isShared(b.host) && labels.contains { $0.lowercased() == name.lowercased() }) }
    }

    /// Названа ли закладка в тексте.
    static func isNamed(_ b: Bookmark, in question: String) -> Bool {
        names(of: b).contains { name in
            question.range(of: name, options: .caseInsensitive) != nil && has("(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: name) + "(?![\\p{L}\\p{N}])", question)
        }
    }

    /// Номера с нуля в порядке ответа. Пусто, если вопрос не про прошлый ответ.
    static func places(in question: String, count: Int, language: String) -> [Int] {
        guard count > 0, question.split(whereSeparator: \.isWhitespace).count <= 8, !TimePhrase.mentionsTime(question),
              question.range(of: #"сохран|збер[іе]г|добав|дода[вн]|\bsaved?\b|\badded\b|\bсам\p{L}{2}\b|най|保存|添加|\bguard(?:é|ad|aste)|\bañad|\bagregu|gespeicher|hinzugef|allererst|enregistr|sauvegard|\bajout|\btoute? premi|sa[čc]uva|\bdoda[otln]|\bnaj"#, options: [.regularExpression, .caseInsensitive]) == nil else { return [] }
        // «Друга» по-украински вторая, а по-русски — друг.
        let all = forms + (language == "uk" ? [(1, #"друг(?:у|а|ої|ий|е|ого)"#)] : [])
        let found = all.filter { question.range(of: "(?<!\\p{L})(?:\($0.1))\(after)", options: [.regularExpression, .caseInsensitive]) != nil }.map { $0.0 < 0 ? count - 1 : $0.0 }
        return Set(found).filter { $0 < count }.sorted()
    }
}
