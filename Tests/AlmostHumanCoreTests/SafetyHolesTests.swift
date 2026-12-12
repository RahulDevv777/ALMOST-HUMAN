import Foundation
import Testing
@testable import AlmostHumanCore

@Test func commandsThatCanWriteRunOrReadSecretsAskFirst() {
    let home = "/Users/x"
    for command in ["uniq list.txt notes.txt", "sort --compress-program=sh big.txt", "sort -uo notes.txt list.txt", "rg --pre=sh word notes",
                    "rg word ~", "grep -d recurse word ~", "rg -t md word", "rg --hidden -g env word", "grep -r word ~", "grep -IR word .", "grep --recursive word ~/.config", "diff -rN ~ /tmp/x", "git diff --output=notes.txt",
                    "find . -fprint0 notes.txt", "file -C -m magic", "ls x(+rm)"] {
        guard case .outward = CommandRules.classify(command, home: home) else { Issue.record("ran without asking: \(command)"); continue }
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
