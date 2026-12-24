import Vnpm.CLI.Run
import Vnpm.Proofs.Run

namespace Tests.Run

open Vnpm Lifecycle.Run

def run : IO Unit := do
  let paths := ({} : Config.Layers).set .user
    {bindings := [("node-gyp",.array [.str "/app/local",.str "/app/second"])]}
  unless CLI.Run.nodeGyp paths == "/app/local,/app/second" do
    throw (IO.userError "joined node-gyp paths")
  let scripts := [("pretest","echo pre"),("test","echo test"),("posttest","echo post"),
    ("restart",""),("preonly","pre"),("postonly","post")]
  let args := ["a b","--flag","'"]
  let test : Step := ⟨"test","echo test",args,false⟩
  -- test/lib/commands/run.js, run pre/post hooks and ignoreScripts.
  unless plan scripts "test" args false false == some [⟨"pretest","echo pre",[],false⟩,
      test,⟨"posttest","echo post",[],false⟩] &&
      plan scripts "test" args true true == some [test] &&
      plan scripts "only" args false true == some [] &&
      plan scripts "only" args false false == none do
    throw (IO.userError "explicit event, hook arguments or missing command")
  unless plan scripts "restart" args false false == some [⟨"restart",restartScript,args,true⟩] &&
      plan scripts "env" args false true == some [⟨"env","env",args,false⟩] &&
      plan [("restart","custom")] "restart" args false true == some [⟨"restart","custom",args,false⟩] do
    throw (IO.userError "incorrect lifecycle defaults")
  let pkg := Json.obj [("name",.str "app"),("scripts",.obj [("test",.str "node t"), ("tape",.str "tape")])]
  unless CLI.Run.listing {} pkg none true ==
      "Lifecycle scripts included in app:\n  test\n    node t\navailable via `npm run`:\n  tape\n    tape\n" &&
      (CLI.Run.missing pkg "tapez" true).contains "npm run tape #" do
    throw (IO.userError "run formatting and suggestions")
  IO.println "Explicit events, missing scripts, pre/post arguments and built-in defaults passed."

end Tests.Run
