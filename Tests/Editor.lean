import Vnpm.Config.Editor

namespace Tests.Editor

open Vnpm.Config

def run : IO Unit := do
  -- test/lib/commands/config.js "config edit", including additional editor arguments.
  let path := "/tmp/test home/.npmrc"
  let ctx : Context := ⟨"/app", "/tmp/test home", "/app/npm", "/usr/bin/node", [], []⟩
  let content := Editor.template ctx .user path "foo=bar\nbar=baz\n"
  unless Editor.invocation "vim  -f\t--" path == some ⟨"vim", ["-f", "--", path]⟩ &&
      (Editor.invocation "" path).isNone && content.contains "bar=baz\nfoo=bar" &&
      content.contains "shown below with default values" && content.contains "; userconfig=~/.npmrc" &&
      (Editor.optionLines ctx).length == 191 do
    throw (IO.userError "invalid editor plan")
  IO.println "Config editor argument and template tests passed."

end Tests.Editor
