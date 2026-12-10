import Foundation
import Testing
@testable import BitKit

/// Spelling language per paragraph (3.14): another Latin-script language when NaturalLanguage is
/// sure; nothing for the usual language, short text or Korean.
@Suite struct SpellingLanguageTests {
    let mac = ["en", "en_GB", "de", "fr", "es", "it", "ko"]
    let phone = ["en_US", "en_GB", "de_DE", "fr_FR", "es_ES", "ko_KR"]

    private func detect(_ s: String, _ available: [String]? = nil, preferred: [String] = ["en-US", "ko-KR"]) -> String? {
        let a = available ?? mac
        return SpellingLanguage.detect(s, available: a, preferred: preferred,
                                       defaultLanguage: SpellingLanguage.defaultLanguage(available: a, preferred: preferred))
    }

    @Test func defaultLanguageSkipsKorean() {
        #expect(SpellingLanguage.defaultLanguage(available: mac, preferred: ["ko-KR", "en-GB"]) == "en_GB")
        #expect(SpellingLanguage.defaultLanguage(available: mac, preferred: ["ko-KR", "en-US"]) == "en")
        #expect(SpellingLanguage.defaultLanguage(available: phone, preferred: ["ko-KR", "en-US"]) == "en_US")
        #expect(SpellingLanguage.defaultLanguage(available: phone, preferred: ["ko-KR"]) == "en_US")
        #expect(SpellingLanguage.defaultLanguage(available: phone, preferred: ["de-AT"]) == "de_DE")
    }

    @Test func detectsOtherLatinLanguages() {
        #expect(detect("Ich habe heute leider keine Zeit, weil ich noch arbeiten muss und morgen sehr früh aufstehe.") == "de")
        #expect(detect("Nous sommes allés au marché ce matin pour acheter des légumes et du pain frais.") == "fr")
        #expect(detect("Ich habe heute leider keine Zeit, weil ich noch arbeiten muss und morgen sehr früh aufstehe.", phone) == "de_DE")
        #expect(detect("Ayer fuimos a la playa con mis amigos y comimos paella en un restaurante pequeño.", phone) == "es_ES")
    }

    @Test func keepsTheDefaultOtherwise() {
        #expect(detect("We went to the market this morning to buy vegetables and fresh bread.") == nil)
        #expect(detect("Guten Tag") == nil)                                   // too short
        #expect(detect("강릉에서 Minjun과 커피를 마셨다. Gangneung coffee street was busy today.") == nil)
        #expect(detect("Ich habe heute leider keine Zeit, weil ich noch arbeiten muss.", preferred: ["de-DE"]) == nil)
        #expect(detect("Ich habe heute leider keine Zeit, weil ich noch arbeiten muss.", ["en", "fr"]) == nil)   // no German checker
    }
}
