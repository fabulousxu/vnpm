import Vnpm.Config.Paths
import Vnpm.Config.Editor
import Vnpm.Lifecycle.Process
import Vnpm.SemVer.Version

namespace Vnpm.Lifecycle.Browse

open Config

def part (s : String) : Bool :=
  !s.isEmpty && s != "." && s != ".." && !s.contains '/' && !s.contains '\x00'

structure Target where
  parts : List String
  descendant : parts ≠ []
  safe : parts.all part = true
  deriving Repr

def Target.path (t : Target) (modules : String) :=
  modules ++ "/" ++ String.intercalate "/" t.parts

/-- Joining the name to "/" before joining it to npm.dir clamps any
    leading parents. A name resolving to the module root is not a target. -/
def target (name : String) : Option Target :=
  let xs := Path.components name
  if h : xs ≠ [] ∧ xs.all part then some ⟨xs,h.1,h.2⟩ else none

def groups : List String → List String
  | [] => []
  | [name] => [name]
  | first :: second :: rest =>
    if first.startsWith "@" then (first ++ "/" ++ second) :: groups rest
    else first :: groups (second :: rest)

/-- edit.js combines scopes first and collapses only the first run
    of /node_modules separators after joining the names. -/
def nested (name : String) : String :=
  let raw := String.intercalate "/node_modules/" (groups (name.splitOn "/"))
  match raw.splitOn "/node_modules" with
  | first :: second :: rest =>
    first ++ "/node_modules" ++ String.intercalate "/node_modules" ((second :: rest).dropWhile String.isEmpty)
  | _ => raw

def edit (input : String) : Option Target := do
  guard (!input.startsWith "/" && !(input.splitOn "/").contains "..")
  target (nested input)

structure Shell where
  name : String
  directory : Target
  interactive : Bool
  command : String
  deriving Repr

def explore (shell : String) (args : List String) : Option Shell := do
  let name :: tail := args | none
  let directory ← target name
  let text := SemVer.trim (String.intercalate " " tail)
  return ⟨name,directory,tail.isEmpty,if text.isEmpty then shell else text⟩

def banner (path : String) :=
  "\nExploring " ++ path ++ "\nType 'exit' or ^D when finished\n\n"

/-- The editor reports a nullable exit code. As in edit.js, an editor
    terminated by a signal has no numeric exit code. -/
def rebuild : Process.Status → Bool
  | .exited 0 | .signaled _ => true
  | _ => false

end Vnpm.Lifecycle.Browse
