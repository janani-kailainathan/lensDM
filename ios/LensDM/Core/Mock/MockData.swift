import Foundation

/// The sample content from the Claude Design prototype.
enum MockData {
    static let wine = PlaceholderTint(a: 0x3A1621, b: 0x2E111A)
    static let ochre = PlaceholderTint(a: 0x3A3018, b: 0x312815)
    static let espresso = PlaceholderTint(a: 0x2A2320, b: 0x221C19)
    static let charcoal = PlaceholderTint(a: 0x1F1A18, b: 0x1A1614)
    static let rose = PlaceholderTint(a: 0x45202C, b: 0x3A1A25)

    static let amaya = Creator(handle: "amaya.cooks", name: "Amaya Perera", isVerified: true, isFeatured: true,
                               followers: 214_000, following: 312, totalLikes: 3_100_000,
                               bio: "Home cooking from Kandy. A new family recipe every Sunday.", tint: wine, role: .bride)
    static let ruwan = Creator(handle: "ruwan.lens", name: "Ruwan Dissanayake", isVerified: true, isFeatured: false,
                               followers: 96_000, following: 410, totalLikes: 1_800_000,
                               bio: "Photographer in Galle. Film and digital, mostly light.", tint: ochre, role: .groom)
    static let kavin = Creator(handle: "kavin.beats", name: "Kavin Raj", isVerified: true, isFeatured: false,
                               followers: 580_000, following: 91, totalLikes: 12_400_000,
                               bio: "Percussion, loops and late nights in Jaffna.", tint: espresso, role: .groom)
    static let nethmi = Creator(handle: "nethmi.travels", name: "Nethmi Silva", isVerified: false, isFeatured: false,
                                followers: 48_000, following: 530, totalLikes: 690_000,
                                bio: "Weekend trails, slow trains and tea country.", tint: ochre, role: .bride)
    static let dilan = Creator(handle: "dilan.codes", name: "Dilan Jayawardena", isVerified: false, isFeatured: false,
                               followers: 12_000, following: 204, totalLikes: 88_000,
                               bio: "Software engineer in Colombo. Small tips, often.", tint: charcoal, role: .groom)
    static let thara = Creator(handle: "thara.dance", name: "Tharanya Siva", isVerified: true, isFeatured: true,
                               followers: 1_200_000, following: 148, totalLikes: 28_700_000,
                               bio: "Classical dancer. Breaking the rules gently.", tint: rose, role: .bride)

    static func video(_ label: String, _ tint: PlaceholderTint, _ seconds: Double) -> PostMedia {
        .video(.placeholder(label: label, tint: tint), duration: seconds)
    }

    static func photos(_ labels: [String], _ tint: PlaceholderTint) -> PostMedia {
        .photos(labels.enumerated().map { i, label in
            .placeholder(label: label, tint: PlaceholderTint(a: i % 2 == 1 ? tint.a : tint.b, b: 0x141110))
        })
    }

    static let posts: [Post] = [
        Post(id: "v1", creator: amaya, media: video("cooking clip · 9:16", wine, 24),
             caption: "Kiribath in 60 seconds. The coconut milk trick my aachchi swore by.",
             tags: "#srilankanfood #breakfast", sound: "Original sound · amaya.cooks",
             likeCount: 48_200, commentCount: 1_204, shareCount: 880),
        Post(id: "p1", creator: ruwan,
             media: photos(["ramparts · 3:4", "lighthouse · 3:4", "street · 3:4", "harbour · 3:4", "sunset · 3:4"], ochre),
             caption: "Galle Fort at golden hour. Five frames from one slow walk along the ramparts.",
             tags: "#galle #photography", sound: "Morning Mist · Sapna",
             likeCount: 36_400, commentCount: 942, shareCount: 2_210),
        Post(id: "v2", creator: kavin, media: video("music clip · 9:16", espresso, 18),
             caption: "Tabla loop over a lo-fi beat. Duet this with your own rhythm.",
             tags: "#tablaloops", sound: "Kandyan Lo-fi · kavin.beats",
             likeCount: 112_000, commentCount: 3_410, shareCount: 5_120),
        Post(id: "v3", creator: nethmi, media: video("travel clip · 9:16", ochre, 20),
             caption: "Sunrise at Ella Rock. 4:30am start, worth every step.",
             tags: "#ellarock #hiking", sound: "Morning Mist · Sapna",
             likeCount: 23_900, commentCount: 612, shareCount: 1_430),
        Post(id: "v4", creator: dilan, media: video("screen recording · 9:16", charcoal, 28),
             caption: "Three keyboard shortcuts that saved me an hour this week.",
             tags: "#codingtips", sound: "Original sound · dilan.codes",
             likeCount: 8_412, commentCount: 204, shareCount: 960),
        Post(id: "p2", creator: amaya,
             media: photos(["ingredients · 3:4", "grate coconut · 3:4", "grind chilli · 3:4", "finished · 3:4"], wine),
             caption: "Pol sambol, step by step. Save this for Sunday.",
             tags: "#polsambol #recipe", sound: "Original sound · amaya.cooks",
             likeCount: 19_800, commentCount: 508, shareCount: 3_120),
        Post(id: "v5", creator: thara, media: video("dance clip · 9:16", rose, 22),
             caption: "Bharatanatyam meets street dance. Part 2 tomorrow.",
             tags: "#dance #fusion", sound: "Thillana Remix · thara.dance",
             likeCount: 301_000, commentCount: 8_820, shareCount: 14_100),
    ]

    static let topComments: [String: (name: String, text: String)] = [
        "v1": ("Ruwani", "Made this today and my father asked for seconds."),
        "p1": ("Senuri", "The lighthouse one is going on my wall."),
        "v2": ("Shan", "Dueting this tonight."),
        "v3": ("Malith", "Which trail did you take from the station?"),
        "v4": ("Ishara", "Number two is going straight into my muscle memory."),
        "p2": ("Fathima", "Step 3 is where I always go wrong."),
        "v5": ("Kaveesha", "The footwork at 0:09 is unreal."),
    ]

    static let commonComments: [(name: String, text: String, time: String, likes: Int)] = [
        ("Ishara", "Saved this for the weekend.", "2h", 312),
        ("Ravi M", "The audio on this is so good.", "5h", 88),
        ("Fathima", "Part 2 please!", "1d", 1_204),
        ("Senuri", "Showing this to my mother right now.", "1d", 57),
    ]

    static let facts: [String: (facts: MatchFacts, porondam: [Int])] = [
        "amaya.cooks": (MatchFacts(age: 27, city: "Kandy", job: "Chef", community: "Sinhala Buddhist", star: "Hasta", rasi: "Kanya", lifePath: 3), [2, 2, 1, 2, 2, 1, 2, 2, 2, 1]),
        "ruwan.lens": (MatchFacts(age: 30, city: "Galle", job: "Photographer", community: "Sinhala Buddhist", star: "Revati", rasi: "Meena", lifePath: 5), [2, 1, 2, 2, 1, 2, 1, 2, 0, 2]),
        "kavin.beats": (MatchFacts(age: 29, city: "Jaffna", job: "Music producer", community: "Tamil Hindu", star: "Pooram", rasi: "Simha", lifePath: 9), [1, 2, 2, 1, 2, 1, 2, 1, 2, 2]),
        "nethmi.travels": (MatchFacts(age: 26, city: "Badulla", job: "Teacher", community: "Sinhala Buddhist", star: "Swathi", rasi: "Thula", lifePath: 6), [2, 2, 2, 2, 2, 2, 1, 2, 2, 2]),
        "dilan.codes": (MatchFacts(age: 31, city: "Colombo", job: "Software engineer", community: "Sinhala Christian", star: "Anuradha", rasi: "Vrischika", lifePath: 1), [1, 0, 2, 1, 1, 2, 2, 1, 2, 1]),
        "thara.dance": (MatchFacts(age: 25, city: "Colombo", job: "Dancer", community: "Tamil Hindu", star: "Uthiradam", rasi: "Makara", lifePath: 2), [2, 2, 1, 2, 2, 2, 2, 1, 2, 2]),
    ]

    static let porondamFactors: [MatchReport.Factor] = [
        .init(name: "Nekath", meaning: "Birth stars agree"),
        .init(name: "Gana", meaning: "Temperament"),
        .init(name: "Mahendra", meaning: "Prosperity and children"),
        .init(name: "Sthree Deerga", meaning: "A long, happy marriage"),
        .init(name: "Yoni", meaning: "Physical harmony"),
        .init(name: "Rashi", meaning: "Moon signs"),
        .init(name: "Rashi Adhipathi", meaning: "Ruling planets are friends"),
        .init(name: "Vashya", meaning: "Mutual attraction"),
        .init(name: "Rajju", meaning: "Long life together"),
        .init(name: "Vedha", meaning: "Free from affliction"),
    ]

    static let poruthamFactors: [MatchReport.Factor] = [
        .init(name: "Dina", meaning: "Health and daily life"),
        .init(name: "Gana", meaning: "Temperament"),
        .init(name: "Mahendra", meaning: "Children and wealth"),
        .init(name: "Stree Deergham", meaning: "Wellbeing of the bride"),
        .init(name: "Yoni", meaning: "Physical harmony"),
        .init(name: "Rasi", meaning: "Moon signs"),
        .init(name: "Rasi Athipathi", meaning: "Lords of the moon signs"),
        .init(name: "Vasya", meaning: "Mutual attraction"),
        .init(name: "Rajju", meaning: "Long married life"),
        .init(name: "Vedhai", meaning: "Free from affliction"),
    ]

    static let me = MyProfile(
        handle: "sahan.f", name: "Sahan Fernando", gender: .male, height: "5' 9\"",
        community: "Sinhala Buddhist", tongue: .sinhala, education: "BSc, University of Colombo",
        job: "Photographer", city: "Colombo", bio: "Weekend photographer. Colombo.", seeking: .bride,
        followers: 1_204, following: 386, totalLikes: 9_870, tint: rose
    )

    /// Sahan's chart: 14 May 1997, 06:42, Negombo. Sample values; the
    /// backend's chart engine works these out.
    static var myChart: MyChart {
        let h = horoscope
        let lifePath = Numerology.lifePath(h.dateOfBirth)
        return MyChart(
            star: "Rohini", rasi: "Vrishabha", lifePath: lifePath,
            porondam: PorondamChart(
                nakath: "Rohini", lagna: .taurus, ganaya: "Manushya",
                chart: SignChart(ascendant: .taurus, planets: [
                    .pisces: ["Sa"], .aries: ["Su", "Me"], .taurus: ["Mo", "Ve"],
                    .cancer: ["Ma"], .leo: ["Ra"], .aquarius: ["Ke"], .capricorn: ["Ju"],
                ]),
                attributes: [("Yoni", "Sarpa"), ("Nadi", "Antya"), ("Vriksha", "Jambu"), ("Pakshi", "Bherunda")]
            ),
            tamil: TamilChart(
                nakshatram: "Rohini", padam: 4, rasi: .taurus, dosham: "None",
                rasiChart: SignChart(ascendant: .taurus, planets: [
                    .pisces: ["Sa"], .aries: ["Su", "Bu"], .taurus: ["Ch", "Sk"],
                    .cancer: ["Se"], .leo: ["Ra"], .capricorn: ["Gu"], .aquarius: ["Ke"],
                ]),
                navamsam: SignChart(ascendant: .cancer, planets: [
                    .aries: ["Gu"], .taurus: ["Su", "Se"], .gemini: ["Ra"], .cancer: ["Ch"],
                    .aquarius: ["Sk"], .capricorn: ["Sa"], .sagittarius: ["Ke"], .libra: ["Bu"],
                ]),
                dasa: "Chandra dasa · 4y 2m 18d"
            ),
            western: WesternChart(
                sun: .taurus, moon: .taurus, rising: .taurus,
                chart: SignChart(ascendant: .taurus, planets: [
                    .taurus: ["Sun", "Moo"], .gemini: ["Mer", "Ven"], .virgo: ["Mar"],
                    .pisces: ["Sat"], .aquarius: ["Jup", "Ura"], .capricorn: ["Nep"], .sagittarius: ["Plu"],
                ]),
                attributes: [("Venus", "Gemini"), ("Mars", "Virgo"), ("Element", "Earth"), ("Modality", "Fixed")]
            ),
            numerology: NumerologyChart(
                lifePath: lifePath,
                destiny: Numerology.destiny(h.nameAtBirth),
                soulUrge: Numerology.soulUrge(h.nameAtBirth)
            )
        )
    }

    static var horoscope: Horoscope {
        var c = DateComponents()
        c.year = 1997; c.month = 5; c.day = 14; c.hour = 6; c.minute = 42
        let date = Calendar.current.date(from: c) ?? .now
        return Horoscope(nameAtBirth: "Sahan Fernando", dateOfBirth: date, timeOfBirth: date, placeOfBirth: "Negombo")
    }

    static let interests = [
        "Cooking", "Cricket", "Music", "Dance", "Comedy", "Travel", "Tech",
        "Fashion", "Learning", "Pets", "Beauty", "Art", "Fitness", "Film",
    ]

    static let tags = ["#kiribath", "#ellarock", "#tablaloops", "#avurudu", "#codingtips", "#dance"]

    static let sounds: [Sound] = [
        Sound(id: "s1", title: "Kandyan Lo-fi", artist: "kavin.beats", posts: "18.2K", length: "1:18", tint: .init(a: 0x2A2320, b: 0x45202C), isHot: true, isForYou: true),
        Sound(id: "s2", title: "Thillana Remix", artist: "thara.dance", posts: "41K", length: "0:32", tint: .init(a: 0x45202C, b: 0x3A1A25), isHot: true, isForYou: true),
        Sound(id: "s3", title: "Morning Mist", artist: "Sapna", posts: "9,684", length: "0:10", tint: .init(a: 0x3A3018, b: 0x312815), isHot: false, isForYou: true),
        Sound(id: "s4", title: "Monsoon Drive", artist: "Nuwan & Lahiru", posts: "202.8K", length: "0:28", tint: .init(a: 0x1F2A24, b: 0x18211C), isHot: true, isForYou: true),
        Sound(id: "s5", title: "Tea Country Strings", artist: "Malini Weerasinghe", posts: "11.3K", length: "1:00", tint: .init(a: 0x3A1621, b: 0x2E111A), isHot: false, isForYou: true),
        Sound(id: "s6", title: "Harbour Lights", artist: "Dinesh & DK Beats", posts: "3,248", length: "0:27", tint: .init(a: 0x2A2320, b: 0x1F1A18), isHot: true, isForYou: false),
        Sound(id: "s7", title: "Original sound", artist: "amaya.cooks", posts: "2,904", length: "0:54", tint: .init(a: 0x3A1621, b: 0x45202C), isHot: false, isForYou: true),
    ]

    static let activity: [ActivityItem] = [
        .init(id: "a1", name: "Nadia Rahman", text: "started following you.", time: "12m", kind: .follow),
        .init(id: "a2", name: "kavin.beats", text: "liked your video.", time: "18m", kind: .like),
        .init(id: "a3", name: "Ishara", text: "commented: “Where is this place?”", time: "1h", kind: .comment),
        .init(id: "a4", name: "thara.dance", text: "dueted your video.", time: "3h", kind: .remix),
        .init(id: "a5", name: "Malith", text: "started following you.", time: "Yesterday", kind: .follow),
    ]

    static let sampleInterests: [Interest] = [
        Interest(id: "i1", person: nethmi, direction: .received, status: .pending, note: "19/20 porondam", time: "2m"),
        Interest(id: "i2", person: thara, direction: .received, status: .pending, note: "18/20 porondam", time: "3h"),
    ]

    static let conversations: [Conversation] = [
        Conversation(id: "m1", name: "Amma", time: "9:12", unread: true, messages: [
            .init(id: "m1-0", fromMe: false, text: "Are you coming home this weekend?"),
            .init(id: "m1-1", fromMe: true, text: "Yes, Saturday morning train."),
            .init(id: "m1-2", fromMe: false, text: "Good. I will make kiribath."),
            .init(id: "m1-3", fromMe: false, text: "Did you eat?"),
        ]),
        Conversation(id: "m2", name: "Nadia Rahman", time: "8:40", unread: true, messages: [
            .init(id: "m2-0", fromMe: true, text: "Saw your hike video. Where was that?"),
            .init(id: "m2-1", fromMe: false, text: "Knuckles range. The waterfall at the top was unreal."),
            .init(id: "m2-2", fromMe: false, text: "Sent a video", isVideo: true),
        ]),
        Conversation(id: "m3", name: "Dilan", time: "Mon", unread: false, messages: [
            .init(id: "m3-0", fromMe: true, text: "Tried your keyboard shortcut from the video."),
            .init(id: "m3-1", fromMe: false, text: "That shortcut actually works"),
        ]),
        Conversation(id: "m4", name: "Weekend hikers", time: "Sun", unread: false, isGroup: true, messages: [
            .init(id: "m4-0", fromMe: false, sender: "Nethmi", text: "Photos from last week are up on my profile."),
            .init(id: "m4-1", fromMe: false, sender: "Ravi", text: "Ella this Saturday?"),
        ]),
    ]

    static let cannedReplies: [String: ChatMessage] = [
        "m1": .init(id: "", fromMe: false, text: "Ok. Take an umbrella, it is raining here."),
        "m2": .init(id: "", fromMe: false, text: "Haha yes, next month. You should come."),
        "m3": .init(id: "", fromMe: false, text: "Told you. Number three is even better."),
        "m4": .init(id: "", fromMe: false, sender: "Malith", text: "I can bring the tent."),
    ]

    static let assistantReplies = [
        "Nethmi is your strongest match right now: 19 of 20 porondam, and your life path numbers sit well together.\n\nShe sent you an interest two minutes ago. A good first message is something about her Ella Rock video.",
        "Rajju is the one families tend to check most closely, because it relates to long life together. When it does not match, many families ask an astrologer whether other factors balance it before deciding.",
        "For an intro video, keep it under 30 seconds: who you are, where you live, what a good Sunday looks like for you. Film near a window for soft light.",
    ]
}
