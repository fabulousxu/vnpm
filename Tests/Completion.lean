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
  unless commands "conf" == ["config"] && commands "a" ==
      ["access", "approve-scripts", "audit", "author", "add"] && commands "compute" == [] do
    throw <| IO.userError "command name completion"
  let c : Cursor := ⟨3, "--re", "--re", ["npm", "trust", "github"],
    ["npm", "trust", "github"], false⟩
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
