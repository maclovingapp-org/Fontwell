import CoreText
import Foundation

/// The writing system a font is made for, when that isn't Latin, with sample text in it.
///
/// Most Bangla, Arabic, Thai or Japanese fonts also hold the Latin alphabet, so a Latin sample
/// draws without complaint and says nothing about the font. These fonts show their own letters
/// instead: the built-in samples (Pangram, Alphabet, Numbers and so on) turn into the same kind
/// of sample in the font's script. Text the user typed is never changed.
enum PreviewScript: String, CaseIterable, Sendable {
    case bengali, devanagari, gurmukhi, gujarati, oriya, tamil, telugu, kannada, malayalam, sinhala
    case thai, lao, khmer, myanmar, tibetan
    case arabic, hebrew, armenian, georgian, ethiopic, cyrillic
    case japanese, kana, korean, simplifiedChinese, traditionalChinese
}

extension PreviewScript {
    /// Names as `ScriptCoverage` stores them on a face.
    private static let byCoverageName: [String: PreviewScript] = [
        "Bengali": .bengali, "Devanagari": .devanagari, "Gurmukhi": .gurmukhi, "Gujarati": .gujarati,
        "Tamil": .tamil, "Telugu": .telugu, "Kannada": .kannada, "Malayalam": .malayalam,
        "Thai": .thai, "Lao": .lao, "Khmer": .khmer, "Myanmar": .myanmar, "Tibetan": .tibetan,
        "Arabic": .arabic, "Hebrew": .hebrew, "Armenian": .armenian, "Georgian": .georgian, "Ethiopic": .ethiopic,
    ]

    /// Google's subset names that differ from the coverage names in more than case.
    private static let coverageNameForSubset: [String: [String]] = [
        "latin-ext": ["Latin Extended"], "japanese": ["Hiragana", "Katakana", "Han"], "korean": ["Hangul"],
        "chinese-simplified": ["Han"], "chinese-traditional": ["Han"], "chinese-hongkong": ["Han"],
    ]

    /// Families used mostly for Latin text although they cover one more script.
    private static let latinFirst: Set<String> = [
        "Poppins", "Fredoka", "Varela Round", "Amatic SC", "Alan Sans", "Bellefair", "Agbalumo", "Arima", "Coiny", "Glegoo", "Rhodium Libre",
    ]

    /// The script a font is made for, from the scripts it covers; nil means Latin (or that it
    /// covers so many that none stands out, like Arial Unicode).
    static func primary(scripts: [String], names: [String]) -> PreviewScript? {
        var hasLatin = false, european = 0, hasCyrillic = false
        var hasHangul = false, hasHan = false, hasHiragana = false
        var others: [PreviewScript] = []
        for script in scripts {
            switch script {
            case "Latin": hasLatin = true
            case "Cyrillic": hasCyrillic = true; european += 1
            case "Latin Extended", "Greek": european += 1
            case "Hangul": hasHangul = true
            case "Han": hasHan = true
            case "Hiragana": hasHiragana = true
            default: if let other = byCoverageName[script] { others.append(other) }
            }
        }
        // East Asian fonts carry Greek and Cyrillic as a matter of course, so those say nothing.
        if hasHangul || hasHan || hasHiragana {
            guard others.count <= 1 else { return nil }
            if hasHangul { return .korean }
            guard hasHan else { return .kana }
            return chinese(names) ?? (hasHiragana ? .japanese : .simplifiedChinese)
        }
        if others.isEmpty { return hasCyrillic && !hasLatin ? .cyrillic : nil }
        guard others.count == 1 else { return nil }
        // A Latin font with two of Greek, Cyrillic and extended Latin is a broad text family
        // (Times New Roman, Rubik); one alone is common in fonts for another script (Thonburi).
        if hasLatin, european >= 2 { return nil }
        if hasLatin, let family = names.first, latinFirst.contains(family) || family.hasPrefix("Rubik") { return nil }
        return others[0]
    }

    /// Simplified or Traditional Chinese, when the font's name says so.
    private static func chinese(_ names: [String]) -> PreviewScript? {
        for name in names {
            let words = Set(name.split { $0 == " " || $0 == "-" || $0 == "_" }.map { $0.lowercased() })
            if !words.isDisjoint(with: ["tc", "hk", "mo", "hant", "traditional", "big5", "pingfangtc", "pingfanghk", "pingfangmo", "mingliu", "pmingliu"]) { return .traditionalChinese }
            if !words.isDisjoint(with: ["sc", "gb", "cn", "hans", "simplified", "gb18030", "songti", "heiti", "kaiti", "yuanti", "simsun", "simhei", "stsong", "stheiti", "stkaiti", "stfangsong"]) { return .simplifiedChinese }
        }
        return nil
    }

    /// The same choice for a Google Fonts family, from its subsets.
    static func primary(googleSubsets subsets: [String], family: String) -> PreviewScript? {
        if subsets.contains("chinese-simplified"), !subsets.contains("japanese") { return .simplifiedChinese }
        if subsets.contains(where: { $0.hasPrefix("chinese-") }), !subsets.contains("japanese") { return .traditionalChinese }
        let scripts = subsets.flatMap { coverageNameForSubset[$0] ?? [$0.capitalized] }
        if let script = primary(scripts: scripts, names: [family]) { return script }
        // Google lists these two; Fontwell's own coverage names don't have them.
        let known = scripts.contains { byCoverageName[$0] != nil }
        if !known, subsets.contains("oriya") { return .oriya }
        if !known, subsets.contains("sinhala") { return .sinhala }
        return nil
    }
}

// MARK: - Sample text

/// Built-in sample text in one script.
struct NativeSample: Equatable, Sendable {
    var sentence: String
    var letters: String
    /// The script's own digits, when fonts for it use them.
    var digits: String?
    /// One letter that shows the script well, for large outlines and monograms.
    var letter: Character
    var paragraph: String?

    /// The sample in this script for the chosen preview text. Built-in samples have a match;
    /// anything the user typed (and Symbols and Multilingual) comes back as it is.
    func text(for previewText: String) -> String {
        switch NativeSample.kinds[previewText] {
        case .sentence: sentence
        case .letters: letters
        case .digits: digits ?? previewText
        case .paragraph: paragraph ?? sentence
        case nil: previewText
        }
    }

    /// A second line that adds something to the first.
    func companion(to text: String) -> String { text == letters ? sentence : letters }

    /// Every character the samples use, once each.
    var characters: String {
        var seen = Set<Unicode.Scalar>()
        var result = String.UnicodeScalarView()
        for scalar in (sentence + letters + (digits ?? "") + (paragraph ?? "") + String(letter)).unicodeScalars where seen.insert(scalar).inserted { result.append(scalar) }
        return String(result)
    }

    private enum Kind { case sentence, letters, digits, paragraph }

    private static let kinds: [String: Kind] = {
        // In the order of `PreviewPreset.builtIns`; Symbols and Multilingual have no match.
        let order: [Kind?] = [.sentence, .sentence, .letters, .letters, .letters, .digits, nil, nil, .sentence, .sentence, .paragraph]
        var kinds: [String: Kind] = [:]
        for (preset, kind) in zip(PreviewPreset.builtIns, order) { kinds[preset.text] = kind }
        return kinds
    }()
}

extension PreviewScript {
    var sample: NativeSample { Self.samples[self]! }

    private static let samples: [PreviewScript: NativeSample] = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.makeSample()) })

    /// Arabic and Hebrew are short: a line that doesn't fit is cut at the right, where they start.
    /// Sentences are pangrams or well-known lines where the script has one, otherwise the opening
    /// of the Universal Declaration of Human Rights. Full stops such as the danda are left out:
    /// many older fonts don't have them.
    private func makeSample() -> NativeSample {
        switch self {
        case .bengali:
            NativeSample(sentence: "আমার সোনার বাংলা, আমি তোমায় ভালোবাসি", letters: "অআইঈউঊঋএঐওঔ কখগঘঙচছজঝঞটঠডঢণতথদধনপফবভমযরলশষসহ", digits: "০১২৩৪৫৬৭৮৯", letter: "ক",
                         paragraph: "সমস্ত মানুষ স্বাধীনভাবে সমান মর্যাদা এবং অধিকার নিয়ে জন্মগ্রহণ করে। তাঁদের বিবেক এবং বুদ্ধি আছে; সুতরাং সকলেরই একে অপরের প্রতি ভ্রাতৃত্বসুলভ মনোভাব নিয়ে আচরণ করা উচিত।")
        case .devanagari:
            NativeSample(sentence: "सभी मनुष्य जन्म से स्वतन्त्र और समान हैं", letters: "अआइईउऊऋएऐओऔ कखगघङचछजझञटठडढणतथदधनपफबभमयरलवशषसह", digits: "०१२३४५६७८९", letter: "क",
                         paragraph: "सभी मनुष्यों को गौरव और अधिकारों के मामले में जन्मजात स्वतन्त्रता और समानता प्राप्त है। उन्हें बुद्धि और अन्तरात्मा की देन प्राप्त है और परस्पर उन्हें भाईचारे के भाव से बर्ताव करना चाहिए।")
        case .gurmukhi:
            NativeSample(sentence: "ਸਾਰਾ ਮਨੁੱਖੀ ਪਰਿਵਾਰ ਜਨਮ ਤੋਂ ਹੀ ਆਜ਼ਾਦ ਹੈ", letters: "ਅਆਇਈਉਊਏਐਓਔ ਕਖਗਘਙਚਛਜਝਞਟਠਡਢਣਤਥਦਧਨਪਫਬਭਮਯਰਲਵਸਹ", digits: "੦੧੨੩੪੫੬੭੮੯", letter: "ਕ")
        case .gujarati:
            NativeSample(sentence: "સર્વ માનવો જન્મથી સ્વતંત્ર અને સમાન હોય છે", letters: "અઆઇઈઉઊઋએઐઓઔ કખગઘચછજઝટઠડઢણતથદધનપફબભમયરલવશષસહળ", digits: "૦૧૨૩૪૫૬૭૮૯", letter: "ક")
        case .oriya:
            NativeSample(sentence: "ସବୁ ମନୁଷ୍ୟ ଜନ୍ମକାଳରୁ ସ୍ୱାଧୀନ", letters: "ଅଆଇଈଉଊଋଏଐଓଔ କଖଗଘଙଚଛଜଝଞଟଠଡଢଣତଥଦଧନପଫବଭମଯରଲଶଷସହ", digits: "୦୧୨୩୪୫୬୭୮୯", letter: "କ")
        case .tamil:
            NativeSample(sentence: "மனிதர் எல்லோரும் சுதந்திரமாகவே பிறக்கின்றனர்", letters: "அஆஇஈஉஊஎஏஐஒஓஔ கஙசஞடணதநபமயரலவழளறன", digits: nil, letter: "க")
        case .telugu:
            NativeSample(sentence: "మానవులందరూ జన్మతః స్వతంత్రులు, సమానులు", letters: "అఆఇఈఉఊఋఎఏఐఒఓఔ కఖగఘచఛజఝటఠడఢణతథదధనపఫబభమయరలవశషసహళ", digits: "౦౧౨౩౪౫౬౭౮౯", letter: "క")
        case .kannada:
            NativeSample(sentence: "ಎಲ್ಲಾ ಮಾನವರೂ ಸ್ವತಂತ್ರರಾಗಿಯೇ ಜನಿಸಿದ್ದಾರೆ", letters: "ಅಆಇಈಉಊಋಎಏಐಒಓಔ ಕಖಗಘಚಛಜಝಟಠಡಢಣತಥದಧನಪಫಬಭಮಯರಲವಶಷಸಹಳ", digits: "೦೧೨೩೪೫೬೭೮೯", letter: "ಕ")
        case .malayalam:
            NativeSample(sentence: "മനുഷ്യരെല്ലാവരും സ്വതന്ത്രരായി ജനിക്കുന്നു", letters: "അആഇഈഉഊഋഎഏഐഒഓഔ കഖഗഘങചഛജഝഞടഠഡഢണതഥദധനപഫബഭമയരലവശഷസഹളഴറ", digits: nil, letter: "ക")
        case .sinhala:
            NativeSample(sentence: "සියලු මනුෂ්‍යයෝ නිදහස්ව උපත ලබා ඇත", letters: "අආඇඈඉඊඋඌඑඒඔඕ කඛගඝචඡජටඨඩඪණතථදධනපඵබභමයරලවශෂසහළ", digits: nil, letter: "ක")
        case .thai:
            NativeSample(sentence: "มนุษย์ทั้งหลายเกิดมามีอิสระและเสมอภาคกัน", letters: "กขคฆงจฉชซฌญฎฏฐฑฒณดตถทธนบปผฝพฟภมยรลวศษสหฬอฮ", digits: "๐๑๒๓๔๕๖๗๘๙", letter: "ก",
                         paragraph: "มนุษย์ทั้งหลายเกิดมามีอิสระและเสมอภาคกันในเกียรติศักดิ์และสิทธิ ต่างมีเหตุผลและมโนธรรม และควรปฏิบัติต่อกันด้วยเจตนารมณ์แห่งภราดรภาพ")
        case .lao:
            NativeSample(sentence: "ມະນຸດທຸກຄົນເກີດມາມີກຽດສັກສີ ແລະ ສິດທິ", letters: "ກຂຄງຈສຊຍດຕຖທນບປຜຝພຟມຢຣລວຫອຮ", digits: "໐໑໒໓໔໕໖໗໘໙", letter: "ກ")
        case .khmer:
            NativeSample(sentence: "មនុស្សទាំងអស់កើតមកមានសេរីភាពនិងសមភាព", letters: "កខគឃងចឆជឈញដឋឌឍណតថទធនបផពភមយរលវសហឡអ", digits: "០១២៣៤៥៦៧៨៩", letter: "ក")
        case .myanmar:
            NativeSample(sentence: "လူတိုင်းသည် လွတ်လပ်စွာ မွေးဖွားလာသူများ ဖြစ်သည်", letters: "ကခဂဃငစဆဇဈညဋဌဍဎဏတထဒဓနပဖဗဘမယရလဝသဟဠအ", digits: "၀၁၂၃၄၅၆၇၈၉", letter: "က")
        case .tibetan:
            NativeSample(sentence: "འགྲོ་བ་མིའི་རིགས་རྒྱུད་ཡོངས་ལ་རང་དབང་འདྲ་མཉམ་དུ་ཡོད", letters: "ཀཁགངཅཆཇཉཏཐདནཔཕབམཙཚཛཝཞཟའཡརལཤསཧཨ", digits: "༠༡༢༣༤༥༦༧༨༩", letter: "ཀ")
        case .arabic:
            NativeSample(sentence: "نص حكيم له سر قاطع", letters: "أ ب ت ث ج ح خ د ذ ر ز س ش ص ض ط ظ ع غ ف ق ك ل م ن ه و ي", digits: "٠١٢٣٤٥٦٧٨٩", letter: "ع",
                         paragraph: "يولد جميع الناس أحرارا متساوين في الكرامة والحقوق، وقد وهبوا عقلا وضميرا وعليهم أن يعامل بعضهم بعضا بروح الإخاء.")
        case .hebrew:
            NativeSample(sentence: "דג סקרן שט בים", letters: "אבגדהוזחטיכךלמםנןסעפףצץקרשת", digits: nil, letter: "א",
                         paragraph: "כל בני האדם נולדו בני חורין ושווים בערכם ובזכויותיהם. כולם חוננו בתבונה ובמצפון, לפיכך חובה עליהם לנהוג איש ברעהו ברוח של אחווה.")
        case .armenian:
            NativeSample(sentence: "Բոլոր մարդիկ ծնվում են ազատ ու հավասար", letters: "ԱաԲբԳգԴդԵեԶզԷէԸըԹթԺժԻիԼլԽխԾծԿկՀհՁձՂղՃճՄմՅյՆնՇշՈոՉչՊպՋջՌռՍսՎվՏտՐրՑցՓփՔքՕօՖֆ", digits: nil, letter: "Ա")
        case .georgian:
            NativeSample(sentence: "ყველა ადამიანი იბადება თავისუფალი და თანასწორი", letters: "აბგდევზთიკლმნოპჟრსტუფქღყშჩცძწჭხჯჰ", digits: nil, letter: "ა")
        case .ethiopic:
            NativeSample(sentence: "የሰው ልጅ ሁሉ ሲወለድ ነጻ ነው", letters: "ሀለሐመሠረሰሸቀበተቸኀነኘአከኸወዐዘዠየደጀገጠጨጰጸፀፈፐ", digits: nil, letter: "አ")
        case .cyrillic:
            NativeSample(sentence: "Съешь же ещё этих мягких французских булок", letters: "АаБбВвГгДдЕеЖжЗзИиЙйКкЛлМмНнОоПпРрСсТтУуФфХхЦцЧчШшЩщЪъЫыЬьЭэЮюЯя", digits: nil, letter: "Ж")
        case .japanese:
            NativeSample(sentence: "色は匂へど散りぬるを 我が世誰ぞ常ならむ", letters: "あいうえおかきくけこさしすせそ アイウエオカキクケコサシスセソ", digits: nil, letter: "あ",
                         paragraph: "すべての人間は、生まれながらにして自由であり、かつ、尊厳と権利とについて平等である。人間は、理性と良心とを授けられており、互いに同胞の精神をもって行動しなければならない。")
        case .kana:
            NativeSample(sentence: "いろはにほへと ちりぬるを", letters: "あいうえおかきくけこさしすせそたちつてとなにぬねの", digits: nil, letter: "あ")
        case .korean:
            NativeSample(sentence: "다람쥐 헌 쳇바퀴에 타고파", letters: "가나다라마바사아자차카타파하", digits: nil, letter: "한",
                         paragraph: "모든 인간은 태어날 때부터 자유로우며 그 존엄과 권리에 있어 동등하다. 인간은 천부적으로 이성과 양심을 부여받았으며 서로 형제애의 정신으로 행동하여야 한다.")
        case .simplifiedChinese:
            NativeSample(sentence: "天地玄黄 宇宙洪荒 日月盈昃 辰宿列张", letters: "永和九年岁在癸丑暮春之初", digits: "一二三四五六七八九十", letter: "永",
                         paragraph: "人人生而自由，在尊严和权利上一律平等。他们赋有理性和良心，并应以兄弟关系的精神相对待。")
        case .traditionalChinese:
            NativeSample(sentence: "天地玄黃 宇宙洪荒 日月盈昃 辰宿列張", letters: "永和九年歲在癸丑暮春之初", digits: "一二三四五六七八九十", letter: "永",
                         paragraph: "人人生而自由，在尊嚴和權利上一律平等。他們賦有理性和良心，並應以兄弟關係的精神相對待。")
        }
    }
}

// MARK: - Fonts

extension FontFace {
    /// The font's own sample when it is made for a script other than Latin, otherwise nil. Cheap:
    /// it reads the scripts stored in the catalog, and the font itself only when there are none.
    var nativeSample: NativeSample? {
        if scripts.isEmpty { return OwnLetters.sample(for: self) }
        return PreviewScript.primary(scripts: scripts, names: [familyName, postScriptName])?.sample
    }

    /// The preview text to draw in this font: a built-in sample in the font's own script, or the
    /// text as it is.
    func sampleText(for previewText: String) -> String {
        nativeSample?.text(for: previewText) ?? previewText
    }
}

/// Sample text for fonts whose script Fontwell has no sample for (Adlam, Cherokee, Javanese and
/// many Noto fonts): the font's own first letters. Symbol and icon fonts have none.
enum OwnLetters {
    private final class Box { let sample: NativeSample?; init(_ sample: NativeSample?) { self.sample = sample } }
    private nonisolated(unsafe) static let cache = NSCache<NSString, Box>()

    static func sample(for face: FontFace) -> NativeSample? {
        let key = "\(face.fileURL.path)#\(face.faceIndex)" as NSString
        if let cached = cache.object(forKey: key) { return cached.sample }
        guard let font = FontRenderCache.shared.font(for: face, size: 12) else { return nil }
        let sample = sample(in: CTFontCopyCharacterSet(font) as CharacterSet)
        cache.setObject(Box(sample), forKey: key)
        return sample
    }

    static func sample(in set: CharacterSet) -> NativeSample? {
        for script in [PreviewScript.oriya, .sinhala] where script.sample.letter.unicodeScalars.allSatisfy(set.contains) { return script.sample }
        var letters: [Character] = []
        // Past Latin, Greek and Cyrillic, up to the end of the historic scripts; compatibility
        // forms, East Asian and private use characters are left out.
        for range in [0x0530...0x1CFF, 0x2C00...0x2DFF, 0xA000...0xABFF, 0x10000...0x16FFF, 0x1E000...0x1EFFF] as [ClosedRange<UInt32>] {
            for value in range {
                guard let scalar = Unicode.Scalar(value), set.contains(scalar) else { continue }
                switch scalar.properties.generalCategory {
                case .otherLetter, .uppercaseLetter: letters.append(Character(scalar))
                default: continue
                }
                if letters.count == 24 { break }
            }
            if letters.count == 24 { break }
        }
        guard letters.count >= 10 else { return nil }
        return NativeSample(sentence: letters.prefix(12).map(String.init).joined(separator: " "), letters: letters.map(String.init).joined(separator: " "), digits: nil, letter: letters[0])
    }
}
