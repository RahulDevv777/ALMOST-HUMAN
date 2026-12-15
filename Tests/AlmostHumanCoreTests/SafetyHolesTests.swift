import Foundation
import Testing
@testable import AlmostHumanCore

@Test func commandsThatCanWriteRunOrReadSecretsAskFirst() {
    // Owner, 2026-12-15: writing over a file the owner has still asks; searching all of home is refused, not asked.
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("holes-\(UUID().uuidString)").path
    try? FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: home + "/notes.txt", contents: Data("x".utf8))
    for command in ["uniq list.txt notes.txt", "sort --compress-program=sh big.txt", "sort -uo notes.txt list.txt", "rg --pre=sh word notes",
                    "rg word ~", "grep -d recurse word ~", "rg -t md word", "rg --hidden -g env word", "grep -r word ~", "grep -IR word .", "grep --recursive word ~/.config", "diff -rN ~ /tmp/x", "git diff --output=notes.txt",
                    "find . -fprint0 notes.txt", "ls x(+rm)", "echo x >> ~/.zprofile"] {
        #expect(CommandRules.classify(command, home: home) != .act, "ran without asking: \(command)")
    }
    for command in ["uniq list.txt", "sort -u list.txt", "grep word list.txt", "grep -r word ~/Documents", "diff a b", "git diff", "find . -name x", "echo '(hi)'"] {
        #expect(CommandRules.classify(command, home: home) == .act, "\(command)")
    }
}

@Test func loginStartupFilesAreNeverWritten() {
    for file in ["~/.zlogin", "~/.zlogout", "~/.bash_login"] {
        #expect(PathRules.check(file, mode: .write(exists: false), home: "/Users/x").verdict.isBlock, "\(file)")
    }
}
