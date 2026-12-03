import Testing
@testable import RuckusCore

@Suite("Speech markup")
struct SpeechMarkupTests {
    @Test func pausesAfterSentencesAndBetweenChoices() {
        let ssml = SpeechMarkup.ssml("Which city is the capital of France? Is it Paris, London, or Rome?")
        #expect(ssml.hasPrefix("<speak>") && ssml.hasSuffix("</speak>"))
        #expect(ssml.contains("France?<break time=\"450ms\"/> Is it"))
        #expect(ssml.contains("Paris,<break time=\"220ms\"/> London,<break time=\"220ms\"/> or Rome?</speak>"))
    }

    @Test func noPauseInsideNumbersOrAtTheEnd() {
        let ssml = SpeechMarkup.ssml("It's 3.14!")
        #expect(ssml == "<speak>It&apos;s 3.14!</speak>")
    }

    @Test func escapesXML() {
        #expect(SpeechMarkup.ssml("Tom & Jerry <3") == "<speak>Tom &amp; Jerry &lt;3</speak>")
    }
}
