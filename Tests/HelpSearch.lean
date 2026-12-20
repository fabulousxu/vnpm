import Vnpm.Commands.HelpSearch

namespace Tests.HelpSearch

open Vnpm.HelpSearch

def run : IO Unit := do
  -- npm test/lib/commands/help-search.js, including the context and color assertions.
  let docs : List Document := [
    ⟨"exec", "the exec command\nhelp has multiple lines of exec help\none of them references exec"⟩,
    ⟨"run", "the scripted run command runs scripts\nand has lines\nsome of which dont match the string run\nor script\nscript"⟩,
    ⟨"help-search", "is the help search command\nthat you get if you run help-search"⟩]
  unless (result ["exec"] docs false false).stdout.contains "Top hits for \"exec\"" &&
      (result ["exec"] docs true false).stdout.contains "has multiple lines of exec help" &&
      (result ["run", "script"] docs false false).stdout.contains "run:3 script:4" &&
      (result ["help-search"] docs true true).stdout.contains "\x1b[34mhelp-search\x1b[39m" &&
      (result ["asdfasdf"] docs false false).stdout == "No matches in help for: asdfasdf\n\n" do
    throw <| IO.userError "help search fixture"
  let many := (List.range 12).map (fun n => Document.mk (toString n) "hit")
  unless ((search ["hit"] many).map Hit.name) == ((List.range 10).map toString) do
    throw <| IO.userError "stable order of ties or limit"
  let text := stripHeader "---\ntitle: ignored\n---\n\nbody\n"
  unless text == "body" && (search ["ignored"] [⟨"doc", text⟩]).isEmpty do
    throw <| IO.userError "header should not be searched"
  let hit := analyze ["HIT"] ⟨"test", "a\nb\nhit\nc\nd\ne\nf\nHIT\ng\nh"⟩
  unless hit.context == [some "b", some "hit", some "c", none, some "f", some "HIT", some "g"] &&
      hit.total == 2 do throw <| IO.userError "skipped windows and separators"
  IO.println "Help search, context windows, result ordering and color tests passed."

end Tests.HelpSearch
