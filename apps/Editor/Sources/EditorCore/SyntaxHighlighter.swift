import Foundation

public enum EditorLanguage: String, CaseIterable, Codable, Identifiable, Sendable {
    case plainText
    case swift
    case python
    case javascript
    case typescript
    case shell
    case c
    case cpp
    case rust
    case go
    case java
    case kotlin
    case csharp
    case ruby
    case php
    case lua
    case sql
    case html
    case css
    case json
    case yaml
    case toml
    case markdown
    case dockerfile
    case makefile
    case hcl
    case graphql
    case protobuf

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .plainText: return "Plain Text"
        case .swift: return "Swift"
        case .python: return "Python"
        case .javascript: return "JavaScript"
        case .typescript: return "TypeScript"
        case .shell: return "Shell"
        case .c: return "C"
        case .cpp: return "C++"
        case .rust: return "Rust"
        case .go: return "Go"
        case .java: return "Java"
        case .kotlin: return "Kotlin"
        case .csharp: return "C#"
        case .ruby: return "Ruby"
        case .php: return "PHP"
        case .lua: return "Lua"
        case .sql: return "SQL"
        case .html: return "HTML / XML"
        case .css: return "CSS"
        case .json: return "JSON"
        case .yaml: return "YAML"
        case .toml: return "TOML / INI"
        case .markdown: return "Markdown"
        case .dockerfile: return "Dockerfile"
        case .makefile: return "Makefile"
        case .hcl: return "HCL / Terraform"
        case .graphql: return "GraphQL"
        case .protobuf: return "Protobuf"
        }
    }

    public var indentSpaces: Int {
        switch self {
        case .json, .yaml, .html, .css, .javascript, .typescript, .ruby, .lua, .hcl, .graphql:
            return 2
        default:
            return 4
        }
    }

    public static func detect(for url: URL?, firstLine: String? = nil) -> EditorLanguage {
        if let url {
            let name = url.lastPathComponent
            let lowerName = name.lowercased()
            let ext = url.pathExtension.lowercased()

            // Filename matches (extensionless dotfiles & build files)
            switch lowerName {
            case "dockerfile", "containerfile":
                return .dockerfile
            case "makefile", "gnumakefile":
                return .makefile
            case "brewfile", "gemfile", "rakefile", "podfile", "vagrantfile":
                return .ruby
            case ".zshrc", ".zshenv", ".zprofile", ".zlogin", ".zlogout",
                 ".bashrc", ".bash_profile", ".profile", ".env", ".env.local",
                 ".env.example", ".hushlogin":
                return .shell
            case ".gitconfig", ".editorconfig":
                return .toml
            case ".gitignore", ".dockerignore":
                return .plainText
            default:
                break
            }
            if lowerName.hasPrefix("dockerfile.") { return .dockerfile }

            switch ext {
            case "swift": return .swift
            case "py", "pyi", "pyw": return .python
            case "js", "jsx", "mjs", "cjs": return .javascript
            case "ts", "tsx", "mts", "cts": return .typescript
            case "sh", "bash", "zsh", "ksh", "fish", "env": return .shell
            case "c", "h", "m": return .c
            case "cpp", "cc", "cxx", "hpp", "hh", "hxx", "mm": return .cpp
            case "rs": return .rust
            case "go": return .go
            case "java": return .java
            case "kt", "kts": return .kotlin
            case "cs": return .csharp
            case "rb", "erb", "rake": return .ruby
            case "php", "phtml": return .php
            case "lua": return .lua
            case "sql", "pgsql", "sqlite": return .sql
            case "html", "htm", "xhtml", "xml", "plist", "svg", "xcconfig", "entitlements": return .html
            case "css", "scss", "sass", "less": return .css
            case "json", "jsonc", "jsonl", "webmanifest": return .json
            case "yml", "yaml": return .yaml
            case "toml", "ini", "conf", "cfg", "properties": return .toml
            case "md", "markdown", "mdx": return .markdown
            case "mk": return .makefile
            case "tf", "tfvars", "hcl": return .hcl
            case "graphql", "gql": return .graphql
            case "proto": return .protobuf
            default: break
            }
        }

        if let firstLine {
            let trimmed = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("#!") {
                let lower = trimmed.lowercased()
                if lower.contains("python") { return .python }
                if lower.contains("bash") || lower.contains("zsh") || lower.contains("/sh") || lower.contains("env sh") || lower.contains("fish") { return .shell }
                if lower.contains("node") || lower.contains("deno") || lower.contains("bun") { return .javascript }
                if lower.contains("swift") { return .swift }
                if lower.contains("ruby") { return .ruby }
                if lower.contains("lua") { return .lua }
                if lower.contains("php") { return .php }
            }
        }

        return .plainText
    }

    public static func detect(filename: String, firstLine: String? = nil) -> EditorLanguage {
        let trimmed = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return detect(for: nil, firstLine: firstLine) }
        return detect(for: URL(fileURLWithPath: "/tmp/\(trimmed)"), firstLine: firstLine)
    }
}

public enum SyntaxTokenKind: Sendable {
    case keyword
    case string
    case comment
    case number
    case type
    case function
    case property
    case preprocessor
    case heading
    case tag
    case operatorToken
}

public struct SyntaxHighlightSpan: Equatable, Sendable {
    public let range: NSRange
    public let kind: SyntaxTokenKind

    public init(range: NSRange, kind: SyntaxTokenKind) {
        self.range = range
        self.kind = kind
    }
}

public enum SyntaxHighlighter {
    public static let maxHighlightCharacters = 150_000

    private struct Rule {
        let regex: NSRegularExpression
        let kind: SyntaxTokenKind
        let captureGroup: Int
    }

    private static func compile(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: options)
    }

    private static func wordRule(_ words: [String], kind: SyntaxTokenKind, caseInsensitive: Bool = false) -> Rule? {
        let joined = words.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        let opts: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
        guard let re = compile("\\b(?:\(joined))\\b", opts) else { return nil }
        return Rule(regex: re, kind: kind, captureGroup: 0)
    }

    private static func rule(_ pattern: String, _ kind: SyntaxTokenKind, options: NSRegularExpression.Options = [], group: Int = 0) -> Rule? {
        guard let re = compile(pattern, options) else { return nil }
        return Rule(regex: re, kind: kind, captureGroup: group)
    }

    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var ruleCache: [EditorLanguage: [Rule]] = [:]

    private static func rules(for language: EditorLanguage) -> [Rule] {
        cacheLock.lock()
        if let cached = ruleCache[language] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let built = buildRules(for: language)
        cacheLock.lock()
        ruleCache[language] = built
        cacheLock.unlock()
        return built
    }

    /// Returns ordered spans where LATER spans override earlier ones (so strings and comments always win).
    public static func highlight(text: String, language: EditorLanguage) -> [SyntaxHighlightSpan] {
        guard language != .plainText, !text.isEmpty, text.utf16.count <= maxHighlightCharacters else {
            return []
        }

        let activeRules = rules(for: language)
        guard !activeRules.isEmpty else { return [] }

        let fullRange = NSRange(location: 0, length: (text as NSString).length)
        var spans: [SyntaxHighlightSpan] = []
        spans.reserveCapacity(128)

        for r in activeRules {
            r.regex.enumerateMatches(in: text, options: [], range: fullRange) { match, _, _ in
                guard let match, r.captureGroup < match.numberOfRanges else { return }
                let rng = match.range(at: r.captureGroup)
                guard rng.location != NSNotFound, rng.length > 0 else { return }
                spans.append(SyntaxHighlightSpan(range: rng, kind: r.kind))
            }
        }
        return spans
    }

    private static func buildRules(for language: EditorLanguage) -> [Rule] {
        var r: [Rule?] = []

        let numRule = rule("\\b(?:0[xX][0-9a-fA-F_]+|0[bB][01_]+|0[oO][0-7_]+|\\d+(?:_\\d+)*(?:\\.\\d+(?:_\\d+)*)?(?:[eE][+-]?\\d+)?)[fFdDlLuUzZ]?\\b", .number)
        let typeRule = rule("\\b[A-Z][A-Za-z0-9_]*\\b", .type)
        let callRule = rule("\\b([a-zA-Z_][A-Za-z0-9_]*)\\s*(?=\\()", .function, group: 1)
        let doubleStr = rule("\"(?:\\\\.|[^\"\\\\\\r\\n])*\"", .string)
        let singleStr = rule("'(?:\\\\.|[^'\\\\\\r\\n])*'", .string)
        let backtickStr = rule("`(?:\\\\.|[^`\\\\])*`", .string)
        let tripleDouble = rule("\"\"\"[\\s\\S]*?\"\"\"", .string)
        let tripleSingle = rule("'''[\\s\\S]*?'''", .string)
        let slashComment = rule("//[^\\r\\n]*", .comment)
        let blockComment = rule("/\\*[\\s\\S]*?\\*/", .comment)
        let hashComment = rule("#[^\\r\\n]*", .comment)
        let dashComment = rule("--[^\\r\\n]*", .comment)
        let htmlComment = rule("<!--[\\s\\S]*?-->", .comment)

        switch language {
        case .plainText:
            return []

        case .swift:
            r += [numRule, typeRule, callRule]
            r.append(rule("@[A-Za-z_][A-Za-z0-9_]*", .preprocessor))
            r.append(rule("#(?:if|else|elseif|endif|available|selector|keyPath|file|line|column|function|error|warning|require|expect)\\b", .preprocessor))
            r.append(wordRule([
                "import", "struct", "class", "enum", "protocol", "extension", "actor", "func",
                "init", "deinit", "var", "let", "static", "public", "private", "internal",
                "fileprivate", "open", "final", "override", "mutating", "nonmutating", "indirect",
                "weak", "unowned", "lazy", "nonisolated", "isolated", "sending", "consuming",
                "if", "else", "guard", "switch", "case", "default", "for", "in", "while", "repeat",
                "return", "break", "continue", "throw", "throws", "rethrows", "try", "catch", "do",
                "defer", "async", "await", "as", "is", "some", "any", "where", "inout", "typealias",
                "associatedtype", "self", "Self", "super", "nil", "true", "false", "get", "set",
                "willSet", "didSet", "subscript", "operator", "precedencegroup", "fallthrough"
            ], kind: .keyword))
            r += [tripleDouble, doubleStr, slashComment, blockComment]

        case .python:
            r += [numRule, typeRule, callRule]
            r.append(rule("^\\s*@[A-Za-z_][A-Za-z0-9_.]*", .preprocessor, options: [.anchorsMatchLines]))
            r.append(wordRule([
                "def", "class", "import", "from", "as", "return", "yield", "async", "await",
                "if", "elif", "else", "for", "while", "in", "not", "and", "or", "is", "try",
                "except", "finally", "raise", "with", "pass", "break", "continue", "lambda",
                "global", "nonlocal", "assert", "del", "match", "case", "True", "False", "None",
                "self", "cls"
            ], kind: .keyword))
            r += [tripleDouble, tripleSingle, doubleStr, singleStr, hashComment]

        case .javascript, .typescript:
            r += [numRule, typeRule, callRule]
            r.append(rule("@[A-Za-z_][A-Za-z0-9_]*", .preprocessor))
            var kws = [
                "import", "export", "from", "default", "function", "return", "const", "let", "var",
                "class", "extends", "new", "this", "super", "if", "else", "switch", "case", "break",
                "continue", "for", "of", "in", "while", "do", "try", "catch", "finally", "throw",
                "async", "await", "yield", "typeof", "instanceof", "void", "delete", "true", "false",
                "null", "undefined", "static", "get", "set"
            ]
            if language == .typescript {
                kws += ["interface", "type", "enum", "namespace", "implements", "declare", "readonly", "public", "private", "protected", "abstract", "override", "as", "keyof", "infer", "never", "unknown", "any", "satisfies", "module"]
            }
            r.append(wordRule(kws, kind: .keyword))
            r += [backtickStr, doubleStr, singleStr, slashComment, blockComment]

        case .shell:
            r += [numRule, callRule]
            r.append(rule("\\$\\{?[A-Za-z_][A-Za-z0-9_]*\\}?", .property))
            r.append(rule("\\$[0-9@*#?$!-]", .property))
            r.append(wordRule([
                "if", "then", "else", "elif", "fi", "for", "in", "do", "done", "while", "until",
                "case", "esac", "function", "select", "local", "export", "readonly", "declare",
                "typeset", "unset", "return", "exit", "break", "continue", "shift", "source",
                "eval", "exec", "trap", "set", "true", "false"
            ], kind: .keyword))
            r += [doubleStr, singleStr, hashComment]

        case .c, .cpp:
            r += [numRule, typeRule, callRule]
            r.append(rule("^\\s*#[a-zA-Z_][a-zA-Z0-9_]*", .preprocessor, options: [.anchorsMatchLines]))
            var kws = [
                "auto", "break", "case", "char", "const", "continue", "default", "do", "double",
                "else", "enum", "extern", "float", "for", "goto", "if", "inline", "int", "long",
                "register", "restrict", "return", "short", "signed", "sizeof", "static", "struct",
                "switch", "typedef", "union", "unsigned", "void", "volatile", "while", "NULL",
                "true", "false", "bool"
            ]
            if language == .cpp {
                kws += ["class", "namespace", "using", "template", "typename", "public", "private", "protected", "virtual", "override", "final", "new", "delete", "this", "try", "catch", "throw", "constexpr", "consteval", "noexcept", "nullptr", "concept", "requires", "co_await", "co_return", "co_yield", "decltype", "explicit", "friend", "mutable", "operator"]
            }
            r.append(wordRule(kws, kind: .keyword))
            r += [doubleStr, singleStr, slashComment, blockComment]

        case .rust:
            r += [numRule, typeRule, callRule]
            r.append(rule("#!?\\[[^\\]]+\\]", .preprocessor))
            r.append(rule("'[a-z_][a-zA-Z0-9_]*", .property))
            r.append(wordRule([
                "fn", "let", "mut", "const", "static", "pub", "use", "mod", "crate", "super",
                "self", "Self", "struct", "enum", "trait", "impl", "for", "in", "while", "loop",
                "if", "else", "match", "return", "break", "continue", "where", "as", "ref",
                "move", "async", "await", "unsafe", "extern", "dyn", "type", "true", "false"
            ], kind: .keyword))
            r += [doubleStr, slashComment, blockComment]

        case .go:
            r += [numRule, typeRule, callRule]
            r.append(wordRule([
                "package", "import", "func", "var", "const", "type", "struct", "interface", "map",
                "chan", "go", "defer", "return", "if", "else", "for", "range", "switch", "case",
                "default", "select", "break", "continue", "fallthrough", "goto", "true", "false",
                "nil", "iota", "string", "int", "int8", "int16", "int32", "int64", "uint", "float64",
                "bool", "byte", "rune", "error", "any"
            ], kind: .keyword))
            r += [backtickStr, doubleStr, slashComment, blockComment]

        case .java, .kotlin, .csharp:
            r += [numRule, typeRule, callRule]
            r.append(rule("@[A-Za-z_][A-Za-z0-9_]*", .preprocessor))
            var kws = ["public", "private", "protected", "static", "final", "abstract", "class", "interface", "enum", "extends", "implements", "new", "return", "if", "else", "switch", "case", "default", "for", "while", "do", "break", "continue", "try", "catch", "finally", "throw", "throws", "void", "boolean", "int", "long", "double", "float", "char", "byte", "short", "true", "false", "null", "this", "super", "import", "package"]
            if language == .kotlin {
                kws += ["fun", "val", "var", "object", "companion", "data", "sealed", "open", "override", "when", "is", "in", "as", "suspend", "inline", "reified", "null", "typealias"]
            } else if language == .csharp {
                kws += ["using", "namespace", "var", "record", "struct", "async", "await", "readonly", "const", "internal", "override", "virtual", "sealed", "foreach", "lock", "yield", "string", "bool", "decimal", "task", "Task", "get", "set"]
            }
            r.append(wordRule(kws, kind: .keyword))
            r += [tripleDouble, doubleStr, singleStr, slashComment, blockComment]

        case .ruby:
            r += [numRule, typeRule, callRule]
            r.append(rule(":[a-zA-Z_][a-zA-Z0-9_]*", .property))
            r.append(rule("[@$][a-zA-Z_][a-zA-Z0-9_]*", .property))
            r.append(wordRule([
                "def", "end", "class", "module", "if", "elsif", "else", "unless", "case", "when",
                "while", "until", "for", "in", "do", "begin", "rescue", "ensure", "raise", "return",
                "yield", "break", "next", "redo", "retry", "require", "require_relative", "include",
                "extend", "attr_reader", "attr_writer", "attr_accessor", "self", "super", "true",
                "false", "nil", "and", "or", "not", "cask", "brew", "tap"
            ], kind: .keyword))
            r += [doubleStr, singleStr, hashComment]

        case .php:
            r += [numRule, typeRule, callRule]
            r.append(rule("\\$[a-zA-Z_][a-zA-Z0-9_]*", .property))
            r.append(wordRule([
                "php", "namespace", "use", "class", "interface", "trait", "extends", "implements",
                "public", "private", "protected", "static", "final", "abstract", "function", "fn",
                "return", "if", "elseif", "else", "switch", "case", "default", "match", "for",
                "foreach", "as", "while", "do", "try", "catch", "finally", "throw", "new", "echo",
                "print", "array", "const", "true", "false", "null", "self", "parent"
            ], kind: .keyword))
            r += [doubleStr, singleStr, slashComment, hashComment, blockComment]

        case .lua:
            r += [numRule, callRule]
            r.append(wordRule([
                "local", "function", "end", "if", "then", "elseif", "else", "for", "in", "while",
                "repeat", "until", "do", "return", "break", "and", "or", "not", "true", "false", "nil"
            ], kind: .keyword))
            r += [rule("\\[\\[([\\s\\S]*?)\\]\\]", .string), doubleStr, singleStr, dashComment]

        case .sql:
            r += [numRule, callRule]
            r.append(wordRule([
                "SELECT", "FROM", "WHERE", "JOIN", "INNER", "LEFT", "RIGHT", "FULL", "OUTER", "ON",
                "GROUP", "BY", "HAVING", "ORDER", "ASC", "DESC", "LIMIT", "OFFSET", "INSERT", "INTO",
                "VALUES", "UPDATE", "SET", "DELETE", "CREATE", "ALTER", "DROP", "TABLE", "INDEX",
                "VIEW", "DATABASE", "SCHEMA", "PRIMARY", "KEY", "FOREIGN", "REFERENCES", "NOT",
                "NULL", "UNIQUE", "DEFAULT", "AS", "AND", "OR", "IN", "IS", "LIKE", "BETWEEN",
                "DISTINCT", "UNION", "ALL", "CASE", "WHEN", "THEN", "ELSE", "END", "EXISTS", "BEGIN",
                "COMMIT", "ROLLBACK", "TRUE", "FALSE"
            ], kind: .keyword, caseInsensitive: true))
            r += [singleStr, doubleStr, dashComment, blockComment]

        case .html:
            r.append(rule("</?([a-zA-Z][a-zA-Z0-9:-]*)", .tag, group: 1))
            r.append(rule("\\b([a-zA-Z_:][a-zA-Z0-9_.:-]*)\\s*=", .property, group: 1))
            r.append(rule("<!DOCTYPE[^>]*>", .preprocessor, options: [.caseInsensitive]))
            r += [doubleStr, singleStr, htmlComment]

        case .css:
            r.append(rule("(?:^|[,\\s])([.#][a-zA-Z_-][a-zA-Z0-9_-]*)", .tag, options: [.anchorsMatchLines], group: 1))
            r.append(rule("([a-zA-Z-]+)\\s*:", .property, group: 1))
            r.append(rule("#[0-9a-fA-F]{3,8}\\b", .number))
            r.append(rule("@[a-zA-Z-]+", .preprocessor))
            r += [numRule, doubleStr, singleStr, blockComment, slashComment]

        case .json:
            r.append(rule("\"((?:\\\\.|[^\"\\\\])*)\"\\s*:", .property, group: 1))
            r += [numRule]
            r.append(wordRule(["true", "false", "null"], kind: .keyword))
            r += [doubleStr, slashComment, blockComment]

        case .yaml:
            r.append(rule("^\\s*([a-zA-Z0-9_.-]+)\\s*:", .property, options: [.anchorsMatchLines], group: 1))
            r += [numRule]
            r.append(wordRule(["true", "false", "null", "yes", "no", "on", "off"], kind: .keyword, caseInsensitive: true))
            r += [doubleStr, singleStr, hashComment]

        case .toml:
            r.append(rule("^\\s*\\[+[^\\]]+\\]+", .type, options: [.anchorsMatchLines]))
            r.append(rule("^\\s*([a-zA-Z0-9_.-]+)\\s*=", .property, options: [.anchorsMatchLines], group: 1))
            r += [numRule]
            r.append(wordRule(["true", "false"], kind: .keyword))
            r += [tripleDouble, tripleSingle, doubleStr, singleStr, hashComment]

        case .markdown:
            r.append(rule("^#{1,6}\\s+.*$", .heading, options: [.anchorsMatchLines]))
            r.append(rule("^\\s*>\\s?.*$", .comment, options: [.anchorsMatchLines]))
            r.append(rule("\\*\\*[^*\\r\\n]+\\*\\*|__[^_\\r\\n]+__", .keyword))
            r.append(rule("\\[[^\\]\\r\\n]+\\]\\([^)\\r\\n]+\\)", .property))
            r.append(rule("```[\\s\\S]*?```", .string))
            r.append(rule("`[^`\\r\\n]+`", .string))

        case .dockerfile:
            r.append(rule("^\\s*(FROM|RUN|CMD|LABEL|EXPOSE|ENV|ADD|COPY|ENTRYPOINT|VOLUME|USER|WORKDIR|ARG|ONBUILD|STOPSIGNAL|HEALTHCHECK|SHELL)\\b", .keyword, options: [.anchorsMatchLines, .caseInsensitive], group: 1))
            r.append(rule("\\$\\{?[A-Za-z_][A-Za-z0-9_]*\\}?", .property))
            r += [doubleStr, singleStr, hashComment]

        case .makefile:
            r.append(rule("^[a-zA-Z0-9_.-]+\\s*:", .heading, options: [.anchorsMatchLines]))
            r.append(rule("^\\s*(include|ifeq|ifneq|ifdef|ifndef|else|endif|export|define|endef)\\b", .keyword, options: [.anchorsMatchLines], group: 1))
            r.append(rule("\\$[(@<^?*+]|\\$\\([^)]+\\)", .property))
            r += [doubleStr, singleStr, hashComment]

        case .hcl:
            r += [numRule]
            r.append(rule("^\\s*(resource|data|variable|output|locals|module|provider|terraform|backend|required_providers|dynamic|for_each)\\b", .keyword, options: [.anchorsMatchLines], group: 1))
            r.append(rule("([a-zA-Z_][a-zA-Z0-9_-]*)\\s*=", .property, group: 1))
            r.append(wordRule(["true", "false", "null"], kind: .keyword))
            r += [doubleStr, slashComment, hashComment, blockComment]

        case .graphql:
            r += [numRule, typeRule]
            r.append(rule("@[a-zA-Z_][a-zA-Z0-9_]*", .preprocessor))
            r.append(wordRule(["query", "mutation", "subscription", "fragment", "on", "type", "interface", "union", "enum", "input", "scalar", "schema", "extend", "implements", "directive", "true", "false", "null"], kind: .keyword))
            r += [tripleDouble, doubleStr, hashComment]

        case .protobuf:
            r += [numRule, typeRule]
            r.append(wordRule(["syntax", "package", "import", "public", "option", "message", "enum", "service", "rpc", "returns", "stream", "oneof", "map", "repeated", "optional", "required", "reserved", "extend", "true", "false"], kind: .keyword))
            r += [doubleStr, slashComment, blockComment]
        }

        return r.compactMap { $0 }
    }
}

public enum EditorTextMetrics {
    public static func lineAndColumn(in text: String, utf16Offset: Int) -> (line: Int, column: Int) {
        let ns = text as NSString
        let clamped = max(0, min(utf16Offset, ns.length))
        var line = 1
        var lineStart = 0
        for i in 0..<clamped {
            if ns.character(at: i) == 10 { // '\n'
                line += 1
                lineStart = i + 1
            }
        }
        return (line, (clamped - lineStart) + 1)
    }

    public static func lineCount(in text: String) -> Int {
        guard !text.isEmpty else { return 1 }
        var count = 1
        for ch in text.utf8 where ch == 10 {
            count += 1
        }
        return count
    }

    /// Returns the UTF-16 start offset of every line (1-based line `n` is at index `n - 1`).
    public static func lineStartOffsets(in text: String) -> [Int] {
        guard !text.isEmpty else { return [0] }
        var offsets: [Int] = [0]
        var utf16Index = 0
        for codeUnit in text.utf16 {
            utf16Index += 1
            if codeUnit == 10 {
                offsets.append(utf16Index)
            }
        }
        return offsets
    }

    /// Returns the 1-based line number for `utf16Offset` in `O(log N)` using `lineStartOffsets`.
    public static func lineNumber(atUTF16Offset utf16Offset: Int, inLineStarts starts: [Int]) -> Int {
        guard !starts.isEmpty else { return 1 }
        var low = 0
        var high = starts.count
        while low < high {
            let mid = (low + high) / 2
            if starts[mid] <= utf16Offset {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return max(1, low)
    }
}
