import Vnpm.Commands.Completion

namespace Tests.Completion

open Vnpm Vnpm.Completion

def run : IO Unit := do
  -- test/lib/commands/completion.js, cursor in middle of word and command/flag providers.
  let env := [("COMP_CWORD", "1"), ("COMP_LINE", "npm install"), ("COMP_POINT", "7")]
  let some cursor := cursor? env ["npm", "install"] | throw <| IO.userError "missing cursor"
  unless cursor.fragment == "ins" && cursor.prior == ["npm"] &&
      (cursor? [] []).isNone && unescape "'hello'" == "hello" &&
      unescape "hello\\ world" == "hello world" do throw <| IO.userError "cursor or quoting"
  -- lib/commands/completion.js indexes the word and slices its context separately.
  let readAt := fun index point =>
    cursor? [("COMP_CWORD", index), ("COMP_LINE", "npm run test"), ("COMP_POINT", point)]
      ["npm", "run", "test"]
  for index in ["0x2", "0o2", " 2e0 ", "2.0"] do
    let some item := readAt index "-1.9" | throw <| IO.userError "missing numeric cursor"
    unless item.word == "test" && item.fragment == "tes" && item.prior == ["npm", "run"] &&
        previousWord item.prior item.index == "run" do
      throw <| IO.userError s!"numeric cursor {index}"
  for (index, expected) in [("1.2", ["npm"]), ("-1", ["npm", "run"]), ("-.8", []),
      ("NaN", []), ("-Infinity", []), ("1e6", ["npm","run","test"]),
      ("Infinity", ["npm","run","test"])] do
    let some item := readAt index "12" | throw <| IO.userError "missing non-index cursor"
    unless item.word == "" && item.fragment == "" && item.prior == expected &&
        previousWord item.prior item.index == "" do
      throw <| IO.userError s!"slice with no current or previous word {index}"
  for point in ["-.8", "NaN", "-Infinity"] do
    let some item := readAt "2" point | throw <| IO.userError "missing start cursor"
    unless item.fragment == "" do throw <| IO.userError s!"point {point} should slice to zero"
  unless previousWord ["npm","--prefix"] (some (.number 9)) == "" do
    throw <| IO.userError "index outside the word array"
  -- Completion.wrap compares code units before the terminal sees any replacement character.
  let inScript := fun (word point : String) =>
    cursor? [("COMP_CWORD", "2"), ("COMP_LINE", "npm run " ++ word), ("COMP_POINT", point)]
      ["npm", "run", word]
  let some half := inScript "a😀" "10" | throw <| IO.userError "missing split cursor"
  let possible := ["a", "a😀", "a🙂", "a🚀tail", "a🪟", "a�", "a𝕏", "a😀"]
  unless half.high? == some 0xd83d && half.suggestions possible == ["a😀", "a🙂", "a🚀tail", "a😀"] &&
      (half.output possible).stdout == "a😀\na🙂\na🚀tail\na😀\n" do
    throw <| IO.userError "UTF-16 prefix, order or duplicates"
  let some whole := inScript "a😀" "11" | throw <| IO.userError "missing whole cursor"
  let some repl := inScript "a�" "10" | throw <| IO.userError "missing replacement cursor"
  let some quoted := inScript "'a'🚀" "12" | throw <| IO.userError "missing quote cursor"
  unless whole.high?.isNone && whole.suggestions possible == ["a😀", "a😀"] &&
      repl.high?.isNone && repl.suggestions possible == ["a�"] &&
      quoted.suggestions ["a'🚀", "a🚀", "a'🪟"] == ["a'🚀"] do
    throw <| IO.userError "surrogate pair completion and quote boundaries"
  unless overlap [1,2,1,2] [9,1,2,1,2,1] == [1,2,1] && overlap [1,2] [2] == [] &&
      overlap [] [2] == [] && overlap [1,2] [] == [] do
    throw <| IO.userError "proper suffix of cursor text"
  -- Fish descriptions and cursor fragments use code unit limits, including
  -- the first and last code points of the supplementary planes.
  for input in ["", "abc", "�測", "πe\u0301", "a🚀b🪟", "𐀀", String.singleton (Char.ofNat 0x10ffff)] do
    let units := Utf16.units input
    for n in [:units.length+3] do
      let clipped := Utf16.takeUnits input n
      let part := units.take n
      let recovered := match Utf16.trailingHigh? part with
        | none => Utf16.units clipped
        | some h => partialUnits clipped h
      unless Utf16.length clipped == min n units.length && recovered == part do
        throw <| IO.userError s!"could not recover UTF-16 prefix {n} from {input}"
  let pad := String.ofList (List.replicate 29 'x')
  unless Utf16.takeUnits (pad ++ "💡rest") 30 == pad ++ "�" &&
      Utf16.takeUnits (pad ++ "💡rest") 31 == pad ++ "💡" do
    throw <| IO.userError "Fish description width"
  unless commands "conf" == ["config"] && commands "a" ==
      ["access", "approve-scripts", "audit", "author", "add"] && commands "compute" == [] do
    throw <| IO.userError "command name completion"
  let c : Cursor := ⟨some (.number 3), "--re", "--re", ["npm", "trust", "github"],
    ["npm", "trust", "github"], false, none⟩
  let .ready items := plan c | throw <| IO.userError "expected custom flags"
  unless (output c.fragment items).stdout == "--repository\n--repo\n--registry\n" &&
      items.contains "--no-allow-publish" && !items.contains "--no-repository" do
    throw <| IO.userError "boolean or alias handling"
  let .ready [] := plan { c with prior := c.prior ++ ["--"] } |
    throw <| IO.userError "flag completion past terminator"
  unless names.length == 124 && names.eraseDups == names && CLI.configKeys.length == 191 do
    throw <| IO.userError "unexpected completion catalog"
  IO.println "Shell completion cursor, command and flag tests passed."

end Tests.Completion
