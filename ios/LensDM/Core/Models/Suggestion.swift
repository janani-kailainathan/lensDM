import Foundation

/// An entry of a list to choose from. The English name is what is saved, so
/// that everyone's Kandy is the same Kandy; the list shows it in the app's language.
struct Suggestion: Hashable, Identifiable, Sendable {
    let name, sinhala, tamil: String
    var id: String { name }

    init(_ name: String, _ sinhala: String, _ tamil: String) { (self.name, self.sinhala, self.tamil) = (name, sinhala, tamil) }

    func shown(in language: AppLanguage) -> String {
        switch language {
        case .sinhala: sinhala
        case .tamil: tamil
        default: name
        }
    }

    /// Finds it in any of the three languages.
    func matches(_ text: String) -> Bool {
        [name, sinhala, tamil].contains { $0.localizedStandardContains(text) }
    }

    private func starts(with text: String) -> Bool {
        [name, sinhala, tamil].contains { $0.range(of: text, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil }
    }

    /// Those that match, the ones that start with the text first.
    static func search(_ text: String, in list: [Suggestion]) -> [Suggestion] {
        guard !text.isEmpty else { return list }
        let found = list.filter { $0.matches(text) }
        return found.filter { $0.starts(with: text) } + found.filter { !$0.starts(with: text) }
    }

    /// The entry that was chosen or typed out, in any language.
    static func exact(_ text: String, in list: [Suggestion]) -> Suggestion? {
        list.first { s in [s.name, s.sinhala, s.tamil].contains { $0.caseInsensitiveCompare(text) == .orderedSame } }
    }
}

extension Suggestion {
    static let towns = [
        Suggestion("Colombo", "කොළඹ", "கொழும்பு"),
        Suggestion("Dehiwala", "දෙහිවල", "தெகிவளை"),
        Suggestion("Mount Lavinia", "ගල්කිස්ස", "கல்கிசை"),
        Suggestion("Moratuwa", "මොරටුව", "மொறட்டுவை"),
        Suggestion("Sri Jayawardenepura Kotte", "ශ්‍රී ජයවර්ධනපුර කෝට්ටේ", "ஸ்ரீ ஜயவர்தனபுர கோட்டை"),
        Suggestion("Nugegoda", "නුගේගොඩ", "நுகேகொடை"),
        Suggestion("Maharagama", "මහරගම", "மகரகமை"),
        Suggestion("Battaramulla", "බත්තරමුල්ල", "பத்தரமுல்லை"),
        Suggestion("Malabe", "මාලබේ", "மாலபே"),
        Suggestion("Kaduwela", "කඩුවෙල", "கடுவெல"),
        Suggestion("Homagama", "හෝමාගම", "ஹோமாகம"),
        Suggestion("Piliyandala", "පිළියන්දල", "பிலியந்தலை"),
        Suggestion("Avissawella", "අවිස්සාවේල්ල", "அவிசாவளை"),
        Suggestion("Gampaha", "ගම්පහ", "கம்பஹா"),
        Suggestion("Negombo", "මීගමුව", "நீர்கொழும்பு"),
        Suggestion("Wattala", "වත්තල", "வத்தளை"),
        Suggestion("Kelaniya", "කැලණිය", "களனி"),
        Suggestion("Kadawatha", "කඩවත", "கடவத்தை"),
        Suggestion("Ja-Ela", "ජා-ඇල", "ஜா-எல"),
        Suggestion("Minuwangoda", "මිනුවන්ගොඩ", "மினுவாங்கொடை"),
        Suggestion("Nittambuwa", "නිට්ටඹුව", "நிட்டம்புவ"),
        Suggestion("Kalutara", "කළුතර", "களுத்துறை"),
        Suggestion("Panadura", "පානදුර", "பாணந்துறை"),
        Suggestion("Horana", "හොරණ", "ஹொரணை"),
        Suggestion("Beruwala", "බේරුවල", "பேருவளை"),
        Suggestion("Aluthgama", "අලුත්ගම", "அளுத்கம"),
        Suggestion("Kandy", "මහනුවර", "கண்டி"),
        Suggestion("Peradeniya", "පේරාදෙණිය", "பேராதனை"),
        Suggestion("Katugastota", "කටුගස්තොට", "கட்டுகஸ்தோட்டை"),
        Suggestion("Gampola", "ගම්පොළ", "கம்பளை"),
        Suggestion("Nawalapitiya", "නාවලපිටිය", "நாவலப்பிட்டி"),
        Suggestion("Matale", "මාතලේ", "மாத்தளை"),
        Suggestion("Dambulla", "දඹුල්ල", "தம்புள்ளை"),
        Suggestion("Nuwara Eliya", "නුවරඑළිය", "நுவரெலியா"),
        Suggestion("Hatton", "හැටන්", "ஹட்டன்"),
        Suggestion("Galle", "ගාල්ල", "காலி"),
        Suggestion("Hikkaduwa", "හික්කඩුව", "ஹிக்கடுவை"),
        Suggestion("Ambalangoda", "අම්බලන්ගොඩ", "அம்பலாங்கொடை"),
        Suggestion("Matara", "මාතර", "மாத்தறை"),
        Suggestion("Weligama", "වැලිගම", "வெலிகம"),
        Suggestion("Hambantota", "හම්බන්තොට", "அம்பாந்தோட்டை"),
        Suggestion("Tangalle", "තංගල්ල", "தங்காலை"),
        Suggestion("Tissamaharama", "තිස්සමහාරාමය", "திஸ்ஸமகாராமை"),
        Suggestion("Jaffna", "යාපනය", "யாழ்ப்பாணம்"),
        Suggestion("Chavakachcheri", "චාවකච්චේරි", "சாவகச்சேரி"),
        Suggestion("Point Pedro", "පේදුරු තුඩුව", "பருத்தித்துறை"),
        Suggestion("Nallur", "නල්ලූර්", "நல்லூர்"),
        Suggestion("Kilinochchi", "කිලිනොච්චිය", "கிளிநொச்சி"),
        Suggestion("Mannar", "මන්නාරම", "மன்னார்"),
        Suggestion("Vavuniya", "වවුනියාව", "வவுனியா"),
        Suggestion("Mullaitivu", "මුලතිව්", "முல்லைத்தீவு"),
        Suggestion("Batticaloa", "මඩකලපුව", "மட்டக்களப்பு"),
        Suggestion("Kattankudy", "කාත්තන්කුඩි", "காத்தான்குடி"),
        Suggestion("Eravur", "ඒරාවූර්", "ஏறாவூர்"),
        Suggestion("Ampara", "අම්පාර", "அம்பாறை"),
        Suggestion("Kalmunai", "කල්මුණේ", "கல்முனை"),
        Suggestion("Akkaraipattu", "අක්කරෙයිපත්තුව", "அக்கரைப்பற்று"),
        Suggestion("Trincomalee", "ත්‍රිකුණාමලය", "திருகோணமலை"),
        Suggestion("Kinniya", "කින්නියා", "கிண்ணியா"),
        Suggestion("Kurunegala", "කුරුණෑගල", "குருநாகல்"),
        Suggestion("Kuliyapitiya", "කුලියාපිටිය", "குளியாப்பிட்டி"),
        Suggestion("Puttalam", "පුත්තලම", "புத்தளம்"),
        Suggestion("Chilaw", "හලාවත", "சிலாபம்"),
        Suggestion("Wennappuwa", "වෙන්නප්පුව", "வென்னப்புவ"),
        Suggestion("Anuradhapura", "අනුරාධපුරය", "அனுராதபுரம்"),
        Suggestion("Polonnaruwa", "පොළොන්නරුව", "பொலன்னறுவை"),
        Suggestion("Badulla", "බදුල්ල", "பதுளை"),
        Suggestion("Bandarawela", "බණ්ඩාරවෙල", "பண்டாரவளை"),
        Suggestion("Welimada", "වැලිමඩ", "வெலிமடை"),
        Suggestion("Monaragala", "මොණරාගල", "மொனராகலை"),
        Suggestion("Wellawaya", "වැල්ලවාය", "வெல்லவாய"),
        Suggestion("Ratnapura", "රත්නපුරය", "இரத்தினபுரி"),
        Suggestion("Balangoda", "බලන්ගොඩ", "பலாங்கொடை"),
        Suggestion("Embilipitiya", "ඇඹිලිපිටිය", "எம்பிலிப்பிட்டி"),
        Suggestion("Kegalle", "කෑගල්ල", "கேகாலை"),
        Suggestion("Mawanella", "මාවනැල්ල", "மாவனெல்லை"),
    ].sorted { $0.name < $1.name }

    static let professions = [
        Suggestion("Accountant", "ගණකාධිකාරී", "கணக்காளர்"),
        Suggestion("Architect", "ගෘහ නිර්මාණ ශිල්පී", "கட்டடக்கலைஞர்"),
        Suggestion("Army, Navy or Air Force", "යුධ, නාවික හෝ ගුවන් හමුදාව", "இராணுவம், கடற்படை அல்லது விமானப்படை"),
        Suggestion("Artist", "කලාකරු", "கலைஞர்"),
        Suggestion("Banker", "බැංකු නිලධාරී", "வங்கி அதிகாரி"),
        Suggestion("Beautician", "රූපලාවණ්‍ය ශිල්පී", "அழகுக்கலை நிபுணர்"),
        Suggestion("Business owner", "ව්‍යාපාරික", "தொழிலதிபர்"),
        Suggestion("Chef", "සූපවේදී", "சமையல் கலைஞர்"),
        Suggestion("Civil engineer", "සිවිල් ඉංජිනේරු", "சிவில் பொறியாளர்"),
        Suggestion("Clerk", "ලිපිකරු", "எழுதுவினைஞர்"),
        Suggestion("Dentist", "දන්ත වෛද්‍ය", "பல் மருத்துவர்"),
        Suggestion("Designer", "නිර්මාණ ශිල්පී", "வடிவமைப்பாளர்"),
        Suggestion("Doctor", "වෛද්‍ය", "மருத்துவர்"),
        Suggestion("Driver", "රියදුරු", "சாரதி"),
        Suggestion("Electrician", "විදුලි කාර්මික", "மின்னியலாளர்"),
        Suggestion("Engineer", "ඉංජිනේරු", "பொறியாளர்"),
        Suggestion("Farmer", "ගොවි", "விவசாயி"),
        Suggestion("Government officer", "රජයේ නිලධාරී", "அரச அதிகாரி"),
        Suggestion("Homemaker", "ගෘහණිය", "இல்லத்தரசி"),
        Suggestion("Hotel manager", "හෝටල් කළමනාකරු", "ஹோட்டல் முகாமையாளர்"),
        Suggestion("Human resources", "මානව සම්පත්", "மனித வளம்"),
        Suggestion("Journalist", "මාධ්‍යවේදී", "ஊடகவியலாளர்"),
        Suggestion("Lawyer", "නීතිඥ", "சட்டத்தரணி"),
        Suggestion("Lecturer", "කථිකාචාර්ය", "விரிவுரையாளர்"),
        Suggestion("Manager", "කළමනාකරු", "முகாமையாளர்"),
        Suggestion("Marketing", "අලෙවිකරණය", "சந்தைப்படுத்தல்"),
        Suggestion("Mechanic", "කාර්මික ශිල්පී", "இயந்திரவியலாளர்"),
        Suggestion("Nurse", "හෙද නිලධාරී", "தாதி"),
        Suggestion("Pharmacist", "ඖෂධවේදී", "மருந்தாளர்"),
        Suggestion("Photographer", "ඡායාරූප ශිල්පී", "புகைப்படக் கலைஞர்"),
        Suggestion("Pilot", "ගුවන් නියමු", "விமானி"),
        Suggestion("Police officer", "පොලිස් නිලධාරී", "பொலிஸ் அதிகாரி"),
        Suggestion("Sales", "විකුණුම්", "விற்பனை"),
        Suggestion("Scientist", "විද්‍යාඥ", "விஞ்ஞானி"),
        Suggestion("Software developer", "මෘදුකාංග සංවර්ධක", "மென்பொருள் உருவாக்குநர்"),
        Suggestion("Student", "ශිෂ්‍ය", "மாணவர்"),
        Suggestion("Tailor", "ඇඳුම් මසන්නා", "தையற்காரர்"),
        Suggestion("Teacher", "ගුරු", "ஆசிரியர்"),
    ]

    /// From school to university.
    static let education = [
        Suggestion("O/L", "සාමාන්‍ය පෙළ", "சாதாரண தரம்"),
        Suggestion("A/L", "උසස් පෙළ", "உயர் தரம்"),
        Suggestion("Vocational training", "වෘත්තීය පුහුණුව", "தொழிற்பயிற்சி"),
        Suggestion("Diploma", "ඩිප්ලෝමාව", "டிப்ளோமா"),
        Suggestion("Higher diploma", "උසස් ඩිප්ලෝමාව", "உயர் டிப்ளோமா"),
        Suggestion("Professional qualification", "වෘත්තීය සුදුසුකම්", "தொழில்சார் தகுதி"),
        Suggestion("Bachelor's degree", "ප්‍රථම උපාධිය", "இளமாணிப் பட்டம்"),
        Suggestion("Master's degree", "පශ්චාත් උපාධිය", "முதுமாணிப் பட்டம்"),
        Suggestion("PhD", "ආචාර්ය උපාධිය", "கலாநிதிப் பட்டம்"),
    ]
}
