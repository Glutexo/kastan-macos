import Foundation

/// The order within each timetable controls how shortcuts appear in help and timetable lists.
/// List Czech spellings here. The lookup also accepts them without diacritics.
/// Multiword cities accept initials with and without connecting words. Established codes take
/// precedence for KV (Karlovy Vary), KO (Kolín) and ML (Mariánské Lázně).
enum IDOSTimetableShortcuts {
    static let byIdentifier = [
        "vlaky": ["v", "t"],
        "autobusy": ["a", "b"],
        "vlakyautobusy": ["va", "av", "tb", "bt"],
        "vlakyautobusymhdvse": ["vše", "all"],
        "pid": ["praha", "pha"],
        "idsjmk": ["jmk", "brno", "bm"],

        // Aš already has the two-letter identifier "as".
        "adamov": ["ad"],
        "benesov": ["bn"],
        "bilina": ["bí"],
        "blansko": ["bk"],
        "bruntal": ["br"],
        "bystrice": ["bnp", "bp"],
        "breclav": ["bv"],
        "ceskalipa": ["čl"],
        "ceskebudejovice": ["čb"],
        "ceskykrumlov": ["čk"],
        "ceskytesin": ["čt"],
        "decin": ["dč"],
        "domazlice": ["do"],
        "duchcov": ["du"],
        "dvurkralove": ["dknl", "dkl"],
        "frydekmistek": ["fm"],
        "havirov": ["ha", "hav"],
        "havlickuvbrod": ["hb"],
        "hodonin": ["ho"],
        "hradeckralove": ["hk"],
        "hranice": ["hr"],
        "cheb": ["ch"],
        "chomutov": ["cv"],
        "chrudim": ["cr"],
        "jablonec": ["jn", "jnn"],
        "jachymov": ["já"],
        "jicin": ["jč"],
        "jihlava": ["ji"],
        "jindrichuvhradec": ["jh"],
        "kadan": ["kad"],
        "karlovyvary": ["kv"],
        "karvina": ["ka", "ki"],
        "kladno": ["kl"],
        "klasterecnadohri": ["klá", "kno"],
        "klatovy": ["kt"],
        "kolin": ["ko"],
        "kostelecnadorlici": ["kos", "kno"],
        "kralupy": ["knv"],
        "krnov": ["kr"],
        "kromeriz": ["km"],
        "kutnahora": ["kh"],
        "kyjov": ["kyj"],
        "liberec": ["lb"],
        "litomerice": ["lt"],
        "litomysl": ["lit"],
        "louny": ["ln"],
        "lovosice": ["lov"],
        "marianskelazne": ["ml"],
        "milevsko": ["mil"],
        "mladaboleslav": ["mb"],
        "most": ["mo", "mal"],
        "nachod": ["ná"],
        "novemestonamorave": ["nmnm", "nmm"],
        "novyjicin": ["nj"],
        "olomouc": ["ol"],
        "opava": ["op"],
        "orlova": ["or"],
        "ostrava": ["ov", "ova"],
        "ostrov": ["os"],
        "pardubice": ["pu", "pce"],
        "pelhrimov": ["pe"],
        "pisek": ["pí"],
        "plzen": ["pm", "plz"],
        "policka": ["pol"],
        "prostejov": ["pv"],
        "prelouc": ["přl"],
        "prerov": ["př"],
        "pribram": ["pb"],
        "rokycany": ["ro"],
        "roudnice": ["rnl", "rl"],
        "rychnov": ["rk", "rnk"],
        "ricany": ["ří"],
        "slany": ["sl"],
        "sokolov": ["so"],
        "strakonice": ["st"],
        "stribro": ["stř"],
        "studenka": ["stu"],
        "spindleruvmlyn": ["šm"],
        "sumperk": ["šu"],
        "tabor": ["tá"],
        "tachov": ["tc"],
        "teplice": ["tp"],
        "trutnov": ["tu"],
        "trebic": ["tř"],
        "trinec": ["tři"],
        "turnov": ["tur"],
        "tynistenadorlici": ["tno", "to"],
        "uherskehradiste": ["uh"],
        "ustinadlabem": ["únl", "úl"],
        "ustinadorlici": ["úno", "úo"],
        "valasskemezirici": ["val", "vm"],
        "varnsdorf": ["var"],
        "velkemezirici": ["vel", "vm"],
        "vimperk": ["vim"],
        "vlasim": ["vla"],
        "vrchlabi": ["vr"],
        "vsetin": ["vs"],
        "vyskov": ["vy"],
        "zabreh": ["záb"],
        "zlin": ["zl", "zao", "zo"],
        "znojmo": ["zn"],
        "zatec": ["žat"],
        "zdarnadsazavou": ["žr", "žns", "žs"],
    ]

    /// Keep both cities in the results when their initials match.
    private static let byShortcut: [String: [String]] = {
        var index: [String: [String]] = [:]
        for (identifier, shortcuts) in byIdentifier.sorted(by: { $0.key < $1.key }) {
            for shortcut in shortcuts {
                index[searchKey(shortcut), default: []].append(identifier)
            }
        }
        return index
    }()

    static func identifiers(forSearchKey key: String) -> [String] {
        byShortcut[key] ?? []
    }

    /// Compare timetable IDs and their shortcuts without case or diacritics.
    static func searchKey(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "cs_CZ"))
    }
}
