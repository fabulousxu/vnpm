import Vnpm.CLI.Result
import Vnpm.Data.Json
import Vnpm.Data.Utf16

namespace Vnpm.HelpSearch

structure Document where
  name : String
  content : String
  deriving Repr, BEq

structure Hit where
  name : String
  context : List (Option String)
  counts : List (String × Nat)
  total : Nat
  deriving Repr, BEq

def stripHeader (source : String) : String := Id.run do
  if source.startsWith "---\n" then
    let lines := ((source.drop 4).toString.splitOn "\n").dropWhile (· != "---")
    if lines.length > 1 then return (String.intercalate "\n" lines.tail).trimAscii.toString
  return source.trimAscii.toString

def containsTerm (terms : List String) (text : String) : Bool :=
  let lower := text.toLower
  terms.any (fun s => lower.contains s.toLower)

/-- npm retains the line before and after a match. The following line is
    checked first, and retained lines are not reconsidered as new anchors. -/
def windows (terms : List String) : List String → List (Option String)
  | [] => []
  | [x] => [if containsTerm terms x then some x else none]
  | x :: y :: rest =>
    if containsTerm terms y then
      some x :: some y :: (rest.take 1).map some ++ windows terms rest.tail
    else if containsTerm terms x then some x :: some y :: windows terms rest
    else none :: windows terms (y :: rest)
termination_by lines => lines.length
decreasing_by all_goals simp <;> omega

def prune (lines : List (Option String)) : List (Option String) :=
  let rev := lines.foldl (fun acc item =>
    if item.isNone && (acc.headD none).isNone then acc else item :: acc) []
  (rev.dropWhile Option.isNone).reverse

def count (term line : String) : Nat :=
  if term.isEmpty then Utf16.length line - 1
  else (line.toLower.splitOn term.toLower).length - 1

def analyze (terms : List String) (doc : Document) : Hit :=
  let lines := (doc.content.splitOn "\n").filter (!·.isEmpty)
  let context := prune (windows terms lines)
  let counts := terms.eraseDups.filterMap fun term =>
    let n := (context.map (fun line => count term (line.getD ""))).sum * terms.count term
    if n > 0 then some (term, n) else none
  ⟨doc.name, context, counts, (counts.map Prod.snd).sum⟩

def before (a b : Hit) : Bool :=
  if a.counts.length != b.counts.length then a.counts.length > b.counts.length
  else if a.total != b.total then a.total > b.total
  else a.context.length >= b.context.length

def search (terms : List String) (docs : List Document) : List Hit :=
  let selected := docs.filter (fun d => containsTerm terms d.content)
  ((selected.map (analyze terms)).mergeSort before).take 10

private def repeatChar (n : Nat) (c : Char) : String :=
  String.ofList (List.replicate n c)

private def highlight (color : Bool) (term line : String) : String := Id.run do
  if !color || term.isEmpty then return line
  let parts := line.toLower.splitOn term.toLower
  let mut rest := line
  let mut output := ""
  for part in parts do
    let plain := (rest.take part.length).toString
    let suffix := (rest.drop part.length).toString
    let word := (suffix.take term.length).toString
    output := output ++ plain
    if !word.isEmpty then output := output ++ "\x1b[34m" ++ word ++ "\x1b[39m"
    rest := (suffix.drop term.length).toString
  return output

private def formatHit (terms : List String) (long color : Bool) (width : Nat) (hit : Hit) : String :=
  let cmd := "npm help " ++ hit.name
  let counts := hit.counts.map fun (key, n) => key ++ ":" ++ toString n
  let text := String.intercalate " " (counts.mergeSort (· <= ·))
  let space := max 1 (width - Utf16.length cmd - Utf16.length text)
  let row := cmd ++ repeatChar space ' ' ++ text
  if !long then row else
    let lines := (hit.context.take 4).filterMap id
    let context := lines.map fun line =>
      String.join (terms.map fun term => highlight color term line) ++ "\n"
    "\n\n" ++ row ++ "\n" ++ repeatChar width '-' ++ "\n" ++ String.join context

def format (terms : List String) (hits : List Hit) (long color : Bool) (width : Nat := 80) : String :=
  let body := String.intercalate "\n" (hits.map (formatHit terms long color width))
  let rule := repeatChar width '—'
  let text := if hits.isEmpty || long then body else
    "Top hits for " ++ String.intercalate " " (terms.map Json.quote) ++ "\n" ++ rule ++
      "\n" ++ body ++ "\n" ++ rule ++ "\n(run with -l or --long to see more context)"
  text.trimAscii.toString

def result (terms : List String) (docs : List Document) (long color : Bool) : CLI.Result :=
  let text := format terms (search terms docs) long color
  .output <| if text.isEmpty then "No matches in help for: " ++ String.intercalate " " terms ++ "\n"
    else text

end Vnpm.HelpSearch
