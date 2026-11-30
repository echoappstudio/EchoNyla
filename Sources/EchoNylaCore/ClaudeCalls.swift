import Foundation

// The four kinds of question EchoNyla asks a model, in a form that suits both Apple Intelligence
// and Claude. Each one has its input, its answer, the JSON shape Claude must answer in, and the
// generic `ClaudeCall` built from it. The app passes its own instruction strings in.

// MARK: - What is this file, what should it be called, and where does it go?

/// One file to ask about. `instructions` are the same for every file of a batch (`ModelPrompt.instructions`).
public struct FileAnswerInput: Equatable, Sendable {
    public var facts: FileFacts
    public var instructions: String
    /// The folders the model may choose from (`AIFolders.choosable(...).map(\.name)`).
    public var folderNames: [String]
    public var currentFolderName: String?
    public var examples: [String]
    /// A picture of the file, when its words don't say enough.
    public var picture: ClaudePicture?
    /// Stays on this Mac: lets the app hand Apple Intelligence its own copy of the picture if
    /// Apple ends up answering. Never part of a request.
    public var localPictureID: UUID?

    public init(facts: FileFacts, instructions: String, folderNames: [String], currentFolderName: String? = nil,
                examples: [String] = [], picture: ClaudePicture? = nil, localPictureID: UUID? = nil) {
        self.facts = facts
        self.instructions = instructions
        self.folderNames = folderNames
        self.currentFolderName = currentFolderName
        self.examples = examples
        self.picture = picture
        self.localPictureID = localPictureID
    }

    /// The question about this one file, exactly as Apple Intelligence gets it.
    public var question: String {
        ModelPrompt.question(facts: facts, currentFolderName: currentFolderName, examples: examples, hasPicture: picture != nil)
    }

    /// True when words read from inside the file (its text or speech) are part of the question.
    public var includesFileText: Bool {
        !facts.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !facts.speech.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public enum ClaudeFileCall {
    /// "none" and then each folder once, as Apple's schema has them.
    public static func folderChoices(_ folderNames: [String]) -> [String] {
        // Names that differ only in capitals are one choice: the answer is matched without regard
        // to case, so two would make it ambiguous.
        var choices = ["none"]
        for name in folderNames where !choices.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { choices.append(name) }
        return choices
    }

    /// The same fields as Apple's `fileSchema`. The scores have no range in the schema
    /// (structured outputs don't take one); `ModelAnswer` brings them into 0...100.
    public static func schema(folderNames: [String]) -> ClaudeJSON {
        ClaudeSchema.object([
            "whatItIs": ClaudeSchema.string("One short sentence, at most 15 words, saying exactly what this file is"),
            "name": ClaudeSchema.string("A clear, specific file name of 2 to 8 words, without extension or date"),
            "nameConfidence": ClaudeSchema.integer("0 to 100: how sure the name says what the file really is"),
            "folder": ClaudeSchema.choice(folderChoices(folderNames), "Exactly one folder from the list, or none"),
            "folderConfidence": ClaudeSchema.integer("0 to 100: how sure the folder is right")
        ])
    }

    public static func call(_ input: FileAnswerInput) -> ClaudeCall {
        ClaudeCall(kind: .file, instructions: input.instructions, userText: input.question, picture: input.picture,
                   output: .json(schema: schema(folderNames: input.folderNames)))
    }

    struct Wire: Decodable {
        var whatItIs: String
        var name: String
        var nameConfidence: ClaudeNumber
        var folder: String
        var folderConfidence: ClaudeNumber
    }

    /// The answer, in the same shape and with the same clamping as Apple's, so the same checks decide.
    public static func answer(from reply: ClaudeReply) throws -> ModelAnswer {
        let wire = try reply.decode(Wire.self)
        return ModelAnswer(whatItIs: wire.whatItIs, name: wire.name, nameConfidence: wire.nameConfidence.int,
                           folder: wire.folder, folderConfidence: wire.folderConfidence.int)
    }
}

/// A whole number that may arrive as 87 or 87.0.
struct ClaudeNumber: Decodable {
    let int: Int

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Int.self) { int = value; return }
        let value = try container.decode(Double.self)
        guard value.isFinite else { throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a number") }
        int = Int(max(-1_000_000, min(1_000_000, value.rounded())))
    }
}

// MARK: - Which files belong together?

/// "Which of these files belong to one named thing?" (new-folder ideas).
public struct GroupsQuestion: Equatable, Sendable {
    public var instructions: String
    /// The numbered list of files.
    public var prompt: String

    public init(instructions: String, prompt: String) {
        self.instructions = instructions
        self.prompt = prompt
    }
}

public struct GroupsAnswer: Codable, Equatable, Sendable {
    public struct Group: Codable, Equatable, Sendable {
        public var name: String
        public var files: [Int]

        public init(name: String, files: [Int]) {
            self.name = name
            self.files = files
        }
    }

    public var groups: [Group]

    public init(groups: [Group]) { self.groups = groups }
}

public enum ClaudeGroupsCall {
    public static let schema = ClaudeSchema.object([
        "groups": ClaudeSchema.array(of: ClaudeSchema.object([
            "name": ClaudeSchema.string("A short folder name for the group, like Kitchen remodel or Denver trip 2026"),
            "files": ClaudeSchema.array(of: ClaudeSchema.integer(), "The numbers of the files in this group")
        ]), "Groups of files that belong to one specific, named project, trip, class, event or case. Usually none. Leave files out when unsure.")
    ])

    public static func call(_ question: GroupsQuestion) -> ClaudeCall {
        ClaudeCall(kind: .groups, instructions: question.instructions, userText: question.prompt, output: .json(schema: schema))
    }

    public static func answer(from reply: ClaudeReply) throws -> GroupsAnswer {
        try reply.decode(GroupsAnswer.self)
    }
}

// MARK: - What goes in this folder?

/// A short note on a folder (from its name and files, or Learn From Its Files). The answer is
/// plain text: one line under 12 words, or "none".
public struct NoteQuestion: Equatable, Sendable {
    public var instructions: String
    public var prompt: String

    public init(instructions: String, prompt: String) {
        self.instructions = instructions
        self.prompt = prompt
    }
}

public enum ClaudeNoteCall {
    public static func call(_ question: NoteQuestion) -> ClaudeCall {
        ClaudeCall(kind: .folderNote, instructions: question.instructions, userText: question.prompt, output: .text)
    }

    /// The note as written, without spaces around it. The app cleans it as it does Apple's.
    public static func answer(from reply: ClaudeReply) throws -> String {
        let text = reply.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw ClaudeReplyFailure(failure: ClaudeFailure(kind: .badAnswer, httpStatus: 200, message: "The note was empty."), reply: reply)
        }
        return text
    }
}

// MARK: - Find a file in plain words

/// A person's description of a file, to turn into search terms.
public struct SearchQuestion: Equatable, Sendable {
    /// The app's search instructions (with today's date).
    public var instructions: String
    /// "Find: ..." as the app words it.
    public var prompt: String

    public init(instructions: String, prompt: String) {
        self.instructions = instructions
        self.prompt = prompt
    }
}

/// Search terms, in the same fields as Apple's `SearchDraft`; the app grounds them as it does today.
public struct SearchAnswer: Codable, Equatable, Sendable {
    public var words: [String]
    public var kinds: [String]
    public var screenshotsOnly: Bool
    public var fromDay: String
    public var toDay: String
    public var source: String

    public init(words: [String], kinds: [String], screenshotsOnly: Bool, fromDay: String, toDay: String, source: String) {
        self.words = words
        self.kinds = kinds
        self.screenshotsOnly = screenshotsOnly
        self.fromDay = fromDay
        self.toDay = toDay
        self.source = source
    }
}

public enum ClaudeSearchCall {
    public static let schema = ClaudeSchema.object([
        "words": ClaudeSchema.array(of: ClaudeSchema.string(),
                                    "Important words to look for in the file's name or text, like dentist or lease. No dates or file types here."),
        "kinds": ClaudeSchema.array(of: ClaudeSchema.string(),
                                    "File types mentioned: pdf, document, spreadsheet, presentation, image, screenshot, audio, video, archive, installer, text. Empty if none."),
        "screenshotsOnly": ClaudeSchema.boolean("true only if the person is looking for a screenshot"),
        "fromDay": ClaudeSchema.string("Earliest date the file could be from, as yyyy-MM-dd, or empty"),
        "toDay": ClaudeSchema.string("Latest date the file could be from, as yyyy-MM-dd, or empty"),
        "source": ClaudeSchema.string("A website or company the file was downloaded from, if mentioned, or empty")
    ])

    public static func call(_ question: SearchQuestion) -> ClaudeCall {
        ClaudeCall(kind: .search, instructions: question.instructions, userText: question.prompt, output: .json(schema: schema))
    }

    public static func answer(from reply: ClaudeReply) throws -> SearchAnswer {
        try reply.decode(SearchAnswer.self)
    }
}
