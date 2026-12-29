import Foundation
import Testing

@testable import SupaVectorSearch

struct SearchTests {
    /// Stands in for the model: each of its numbers is one thing that a sentence can be about.
    private static let things = [["baby", "parental", "newborn"], ["dog", "animals", "pets"], ["rent", "euros"], ["garden", "lavender"], ["rocket"]]
    private actor Count {
        var texts = 0
        func add(_ more: Int) { texts += more }
    }
    private static func numbers(_ text: String) -> [Float] {
        things.map { words in words.contains { text.lowercased().contains($0) } ? 1 : 0 } + [0.01]
    }
    private let search = Search(meaning: Meaning { $0.map(SearchTests.numbers) })
    private let text = "The garden was planted with lavender last year.\n\nParental leave: 14 weeks are granted with full salary.\n\nAnimals may be kept with written consent only."

    @Test func sentencesAreWhole() {
        #expect(Meaning.sentences(of: "The first sentence goes over\ntwo lines of it. The second is short enough too.") == ["The first sentence goes over two lines of it.", "The second is short enough too."])
        // A heading says what the next sentence is about.
        #expect(Meaning.sentences(of: "Parental leave\n\nFourteen weeks are granted to all.") == ["Parental leave Fourteen weeks are granted to all."])
        #expect(Meaning.sentences(of: "- Pets need the consent of the owner\n- Rent is due on the third day") == ["- Pets need the consent of the owner", "- Rent is due on the third day"])
        #expect(Meaning.sentences(of: "Thanks") == ["Thanks"] && Meaning.sentences(of: " \n ").isEmpty)
        #expect(Meaning.sentences(of: Array(repeating: "word", count: 200).joined(separator: " ")).count == 3)
    }

    @Test func aPassageIsFoundInOtherWords() async {
        let passages = Passage.passages(of: String(repeating: "Minutes are written by the assistant of the board. ", count: 60) + "\n\n" + text, source: "rules.txt")
        let question = "I am having a baby. How long can I stay at home?"
        #expect(passages.count == 5)
        #expect(await Search(meaning: nil).find(question, in: passages).isEmpty)
        #expect(await search.find(question, in: passages).first?.text.contains("14 weeks") == true)
        // Nothing is near, so nothing is made up.
        #expect(await search.find("When does the rocket start?", in: passages).isEmpty)
    }

    @Test func wordsStillCount() async {
        // Five passages are near in meaning, and the one with the number that was asked for is not.
        let near = (1...9).map { "Parental matter \($0) is handled by the office.\n\n" + String(repeating: "Files are kept in the archive for later use. ", count: 14) }
        let passages = Passage.passages(of: near.joined(separator: "\n\n") + "\n\nCase QX-7741 was closed in spring without a result.")
        let found = await search.find("What about the baby in case QX-7741?", in: passages)
        #expect(found.first?.text.contains("Parental matter 1 ") == true)
        // The best by words comes right after the best by meaning.
        #expect(found.count > 1 && found[1].text.contains("closed in spring"))
        #expect(found.count <= 10 && Set(found).count == found.count)
    }

    @Test func eachWayCanBeTurnedOff() async {
        let texts = Words(Passage.passages(of: text + "\n\n" + String(repeating: "Minutes are written by the assistant. ", count: 30) + "\n\nThe baby of the neighbours is called Rex."))
        let byMeaning = await search.find("What about the baby Rex?", in: texts, byWords: 0)
        // The stand-in takes "parental" for a word about rent as well, so that passage is a little less near.
        #expect(byMeaning.count == 2 && byMeaning[0].text.contains("neighbours") && byMeaning[1].text.contains("14 weeks"))
        let byWords = await search.find("What about the baby Rex?", in: texts, byMeaning: 0)
        #expect(byWords.count == 1 && byWords[0].text.contains("neighbours"))
    }

    @Test func textsOfAnyKindAreSearched() async {
        let things = ["A lead for small dogs, red", "Lavender for the garden, in a pot", "", "Rent a van by the day", "Food for pets of all kinds"]
        // By meaning the dog lead and the food for pets, in their order. By words the lead, which is there already.
        #expect(await search.find("something for my dog", among: things) == [0, 4])
        #expect(await search.find("lavender pot", among: things, byMeaning: 0) == [1])
        #expect(await search.find("When does the rocket start?", among: things).isEmpty)
        #expect(await search.find("dog", among: []).isEmpty)
        let texts = Words(things.map { Passage(text: $0) })
        #expect(await search.places(of: "something for my dog", in: texts, byMeaning: 1, byWords: 0) == [0])
    }

    @Test func itGoesOnWithoutTheModel() async {
        let passages = Passage.passages(of: text)
        let gone = Search(meaning: Meaning { _ in throw Meaning.Trouble("not here") })
        #expect(await gone.find("May I keep animals?", in: passages).first?.text.contains("written consent") == true)
        let silent = Search(meaning: Meaning { _ in [] })
        #expect(await silent.find("May I keep animals?", in: passages).first?.text.contains("written consent") == true)
    }

    @Test func theModelSaysWhatIsWrong() async {
        await #expect(throws: Meaning.Trouble("not here")) { try await Meaning { _ in throw Meaning.Trouble("not here") }.check() }
        await #expect(throws: Meaning.Trouble.self) { try await Meaning { _ in [] }.check() }
        await #expect(throws: Never.self) { try await Meaning { $0.map(SearchTests.numbers) }.check() }
    }

    @Test func nothingIsWorkedOutTwice() async {
        let count = Count()
        let meaning = Meaning { await count.add($0.count); return $0.map(Self.numbers) }
        await meaning.prepare(text)
        #expect(await count.texts == 3)
        let passages = Passage.passages(of: text, source: "rules.txt")
        #expect(await meaning.best(["A baby comes soon to us"], in: passages, count: 3) == [0])
        #expect(await count.texts == 4)
        #expect(await meaning.best(["A baby comes soon to us"], in: passages, count: 3) == [0])
        #expect(await count.texts == 4)
    }

    @Test func oneSentenceTheModelCannotReadIsLeftOut() async {
        let count = Count()
        // The model fails for every batch that has the sentence about lavender in it.
        let meaning = Meaning { texts in
            await count.add(1)
            if texts.contains(where: { $0.contains("lavender") }) { throw Meaning.Trouble("too long") }
            return texts.map(Self.numbers)
        }
        let passages = Passage.passages(of: text).flatMap { $0.text.split(separator: "\n\n").map { Passage(text: String($0)) } }
        #expect(await meaning.best(["A baby comes soon to us"], in: passages, count: 3) == [1])
        // It was looked for by halves: the question, three failures with a small request after each, and the two
        // sentences that can be read. It is remembered, so nothing is asked again.
        let asked = await count.texts
        #expect(asked == 9)
        #expect(await meaning.best(["Something for the garden"], in: passages, count: 3) == [])
        #expect(await meaning.best(["A baby comes soon to us"], in: passages, count: 3) == [1])
        #expect(await count.texts == asked + 1)
        // A question that it cannot read is searched by words.
        #expect(await meaning.best(["Where is the lavender in the garden?"], in: passages, count: 3) == nil)
        #expect(await Search(meaning: meaning).find("Where is the lavender in the garden?", in: passages).count == 1)
    }

    @Test func aModelThatIsGoneIsNotAskedForEachSentence() async {
        let count = Count()
        let meaning = Meaning { _ in await count.add(1); throw Meaning.Trouble("not here") }
        let many = (1...600).map { Passage(text: "Sentence number \($0) is about the garden in spring.") }
        #expect(await meaning.best(["A baby comes soon to us"], in: many, count: 3) == nil)
        // The question and one small request to see whether it answers, and nothing more.
        #expect(await count.texts == 2)
    }

    @Test func longTextsAreLeftToTheWords() async {
        let meaning = Meaning(mostSentences: 2) { $0.map(Self.numbers) }
        #expect(await meaning.best(["A baby comes soon to us"], in: Passage.passages(of: text), count: 3) == nil)
        #expect(await Search(meaning: meaning).find("Is leave granted?", in: Passage.passages(of: text)).count == 1)
    }
}
