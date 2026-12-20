import Vnpm.Data.FilePattern
import Vnpm.SemVer.Version

namespace Vnpm.Archive.Ignore

structure Rule where
  includeFile : Bool
  patterns : List (FilePattern.Pattern × String)

/-- Every full match contains each run of literal tokens. Use the longest
    such run to avoid repeatedly splitting long paths on deep walks. Never
    apply this rejection to a partial match. -/
def literal (p : FilePattern.Pattern) : String := Id.run do
  let mut longest := ""
  for part in p.parts do
    let mut word := ""
    for token in part.tokens do
      match token with
      | .literal c =>
        word := word.push c
        if word.length > longest.length then longest := word
      | _ => word := ""
  return longest

def rule (input : String) : Option Rule := do
  let text := SemVer.trim input
  guard (!text.isEmpty && !text.startsWith "#")
  let bangs := (text.takeWhile (· == '!')).toString.length
  let pat := (text.drop bangs).toString
  guard (!pat.isEmpty)
  return ⟨bangs % 2 == 1, (FilePattern.compile pat true true true).map fun p => (p, literal p)⟩

def parse (text : String) : List Rule := (text.splitOn "\n").filterMap rule

def defaults : List Rule := [
  ".npmignore", ".gitignore", "**/.git", "**/.svn", "**/.hg", "**/CVS",
  "**/.git/**", "**/.svn/**", "**/.hg/**", "**/CVS/**", "/.lock-wscript",
  "/.wafpickle-*", "/build/config.gypi", "npm-debug.log", "**/.npmrc",
  ".*.swp", ".DS_Store", "**/.DS_Store/**", "._*", "**/._*/**", "*.orig",
  "/archived-packages/**"].filterMap rule

def strict : List Rule := [
  "/.git", "!/package.json", "!/readme{,.*[^~$]}", "!/copying{,.*[^~$]}",
  "!/license{,.*[^~$]}", "!/licence{,.*[^~$]}", "/.git", "/node_modules",
  ".npmrc", "/package-lock.json", "/npm-shrinkwrap.json", "/yarn.lock",
  "/pnpm-lock.yaml", "/bun.lockb", "/bun.lock", "/.npm-extension.mjs", "/.npm-extension.cjs"
  ].filterMap rule

def Rule.applies (r : Rule) (path : String) (directory : Bool) (base : Option String) : Bool :=
  r.patterns.any fun (p, required) =>
    if !(directory && r.includeFile) && !required.isEmpty && !path.contains required then false else
    let target := if p.anchored then "/" ++ path else path
    p.test target || (directory &&
      (p.test (target ++ "/") || (r.includeFile && p.test target true) ||
        (!p.anchored && p.parts.length == 1 && base.any fun name =>
          p.test (name ++ "/") || (r.includeFile && p.test name true))))

structure Frame where
  rules : List Rule
  exact : Bool

/-- The order is root-first. A directory only visited because it might
    contain an exception cannot un-ignore unrelated files beneath it. -/
def allows (frames : List Frame) (path : String) (directory := false) : Bool := Id.run do
  let mut included := true
  let mut relative := path.toLower
  for frame in frames do
    if !included && !frame.exact then return false
    let base := if relative.contains '/' then (relative.splitOn "/").getLast? else none
    for r in frame.rules do
      if r.includeFile != included && r.applies relative directory base then
        included := r.includeFile
    relative := ((relative.dropWhile (· != '/')).drop 1).toString
  return included

def ignoreFile (npm git : Option String) : List Rule :=
  parse ((npm.orElse fun _ => git).getD "")

def child (npm git : Option String) (exact : Bool) : Frame :=
  ⟨defaults ++ ignoreFile npm git ++ ["/.git"].filterMap rule, exact⟩

end Vnpm.Archive.Ignore
