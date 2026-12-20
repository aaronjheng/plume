import AppKit
import Plume
import SwiftTreeSitter
import SwiftUI

/// Paint walks for the bundled bash/lua/css profiles, structured after the
/// core package's JSON/XML/JS walks: depth-first recursion, node types
/// in, role colors out, unknown nodes fall through to their children so
/// grammar drift costs a color, never a crash. Colors read from the
/// host's `EditorTheme` tokens at paint time, exactly like the core
/// walks. Internal: the presets are the only consumers; hosts with
/// different semantics write their own walks.
enum LanguagePaints {
    // MARK: - Bash

    /// Anonymous bash tokens that read as keywords: shell statements,
    /// declarations, and builtins. Anything not on the list falls
    /// through to the generic recursion.
    private static let bashKeywordTokens: Set<String> = [
        "if", "then", "else", "elif", "fi", "for", "in", "do", "done",
        "while", "until", "case", "esac", "function", "select", "coproc",
        "return", "local", "export", "readonly", "declare", "unset",
        "source", "exit", "time",
    ]

    static func bash(
        node: Node, length: Int, cursor: inout Int, runs: inout [(NSRange, NSColor)]
    ) {
        guard let type = node.nodeType, !node.isMissing else { return }
        switch type {
        case "comment":
            leaf(node, NSColor(EditorTheme.syntaxComment ?? EditorTheme.syntaxPlain), length, &cursor, &runs)
        case "string", "raw_string", "heredoc_body", "ansic_string":
            leaf(node, NSColor(EditorTheme.syntaxString), length, &cursor, &runs)
        case "number":
            leaf(node, NSColor(EditorTheme.syntaxNumber), length, &cursor, &runs)
        case "variable_name":
            leaf(node, NSColor(EditorTheme.syntaxVariable ?? EditorTheme.syntaxKey), length, &cursor, &runs)
        case "test_operator":
            leaf(node, NSColor(EditorTheme.syntaxKey), length, &cursor, &runs)
        default:
            if node.childCount == 0, bashKeywordTokens.contains(type) {
                leaf(node, NSColor(EditorTheme.syntaxKeyword), length, &cursor, &runs)
            } else {
                forEachChild(node) { bash(node: $0, length: length, cursor: &cursor, runs: &runs) }
            }
        }
    }

    // MARK: - Lua

    /// Anonymous lua tokens that read as keywords: the language's
    /// statement and literal words.
    private static let luaKeywordTokens: Set<String> = [
        "and", "break", "do", "else", "elseif", "end", "false", "for",
        "function", "goto", "if", "in", "local", "nil", "not", "or",
        "repeat", "return", "then", "true", "until", "while",
    ]

    /// Lua literal constants painted with the constant token.
    private static let luaConstantTokens: Set<String> = [
        "true", "false", "nil",
    ]

    static func lua(
        node: Node, length: Int, cursor: inout Int, runs: inout [(NSRange, NSColor)]
    ) {
        guard let type = node.nodeType, !node.isMissing else { return }
        switch type {
        case "comment":
            leaf(node, NSColor(EditorTheme.syntaxComment ?? EditorTheme.syntaxPlain), length, &cursor, &runs)
        case "string", "string_content":
            leaf(node, NSColor(EditorTheme.syntaxString), length, &cursor, &runs)
        case "number":
            leaf(node, NSColor(EditorTheme.syntaxNumber), length, &cursor, &runs)
        case "function_name", "method":
            // API member chains (`redis.call`) read as one function-colored
            // surface, matching the core JS callee treatment.
            leaf(node, NSColor(EditorTheme.syntaxFunction ?? EditorTheme.syntaxKey), length, &cursor, &runs)
        case "identifier":
            leaf(node, NSColor(EditorTheme.syntaxVariable ?? EditorTheme.syntaxKey), length, &cursor, &runs)
        default:
            if node.childCount == 0, luaConstantTokens.contains(type) {
                leaf(
                    node, NSColor(EditorTheme.syntaxConstant ?? EditorTheme.syntaxKeyword),
                    length, &cursor, &runs)
            } else if node.childCount == 0, luaKeywordTokens.contains(type) {
                leaf(node, NSColor(EditorTheme.syntaxKeyword), length, &cursor, &runs)
            } else {
                forEachChild(node) { lua(node: $0, length: length, cursor: &cursor, runs: &runs) }
            }
        }
    }

    // MARK: - CSS

    /// Anonymous CSS tokens that read as keywords: the media/supports
    /// query connectives plus the at-rule literals that their statements
    /// spell out directly (other at-rules come through the named
    /// `at_keyword` node instead). Anything not on the list falls through
    /// to the generic recursion.
    private static let cssKeywordTokens: Set<String> = [
        "and", "or", "not", "only",
        "@media", "@charset", "@namespace", "@keyframes", "@supports", "@scope",
    ]

    static func css(
        node: Node, length: Int, cursor: inout Int, runs: inout [(NSRange, NSColor)]
    ) {
        guard let type = node.nodeType, !node.isMissing else { return }
        switch type {
        case "comment", "js_comment":
            leaf(node, NSColor(EditorTheme.syntaxComment ?? EditorTheme.syntaxPlain), length, &cursor, &runs)
        case "string_value":
            leaf(node, NSColor(EditorTheme.syntaxString), length, &cursor, &runs)
        case "integer_value", "float_value", "color_value":
            leaf(node, NSColor(EditorTheme.syntaxNumber), length, &cursor, &runs)
        case "property_name", "class_name", "id_name", "attribute_name",
            "feature_name", "keyframes_name":
            leaf(node, NSColor(EditorTheme.syntaxKey), length, &cursor, &runs)
        case "function_name":
            // `var`, `calc`, `rgb` read as one function-colored surface,
            // matching the lua/JS callee treatment.
            leaf(node, NSColor(EditorTheme.syntaxFunction ?? EditorTheme.syntaxKey), length, &cursor, &runs)
        case "tag_name", "at_keyword", "important", "important_value", "from", "to":
            leaf(node, NSColor(EditorTheme.syntaxKeyword), length, &cursor, &runs)
        default:
            if node.childCount == 0 {
                if !node.isNamed {
                    if cssKeywordTokens.contains(type) {
                        leaf(node, NSColor(EditorTheme.syntaxKeyword), length, &cursor, &runs)
                    } else {
                        // Delimiters and selector punctuation (`{ } : ; , . #`).
                        leaf(node, NSColor(EditorTheme.syntaxPlain), length, &cursor, &runs)
                    }
                }
                // Other named leaves (plain values like `solid` or named
                // colors) stay the default text color: the walk sees node
                // types, not token text.
            } else {
                forEachChild(node) { css(node: $0, length: length, cursor: &cursor, runs: &runs) }
            }
        }
    }

    // MARK: - Shared leaves

    /// Emits one colored run for the node's UTF-16 range (`Node.range` is
    /// already in UTF-16 units on SwiftTreeSitter), clamped against the
    /// document length.
    private static func leaf(
        _ node: Node, _ color: NSColor, _ length: Int,
        _ cursor: inout Int, _ runs: inout [(NSRange, NSColor)]
    ) {
        let range = node.range
        var location = min(max(range.location, 0), length)
        var end = min(max(NSMaxRange(range), location), length)
        if end < location { end = location }
        location = min(location, end)
        guard end - location > 0 else { return }
        if location > cursor { cursor = location }
        runs.append((NSRange(location: location, length: end - location), color))
        cursor = end
    }

    private static func forEachChild(_ node: Node, _ paint: (Node) -> Void) {
        for index in 0..<node.childCount {
            if let child = node.child(at: index) { paint(child) }
        }
    }
}
