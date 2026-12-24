import Vnpm.Config.Editor
import Vnpm.CLI.Progress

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
  let interactive : OutputStreams := ⟨true,true,some "xterm"⟩
  let base : Layers := {streams := interactive}
  let loaded := Dependencies.flatten (base.set .defaults (defaults ctx "12" interactive))
  unless loaded.flag "progress" && loaded.showProgress && loaded.logColor && loaded.stdoutColor &&
      !({loaded with streams := {interactive with term := some "dumb"}} : Layers).showProgress do
    throw (IO.userError "configuration lost terminal settings")
  let ci := {ctx with env := [("CI","true")]}
  let passive := base.set .defaults (defaults ci "12" interactive)
  unless !passive.showProgress && (passive.set .cli {bindings := [("progress",.flag true)]}).showProgress do
    throw (IO.userError "CI changed explicit progress")
  let result := Vnpm.CLI.editorResult loaded 1
  let displayed := Vnpm.CLI.Progress.finish loaded {result with stdout := "\x1b[1G", stderr := "\x1b[0K\n"}
  let mark := Vnpm.CLI.Progress.repaint false
  unless displayed.exitCode == 1 && displayed.stdout == "^[[1G" &&
      displayed.stderr == mark ++ "^[[0K\n" ++ mark ++ mark && !displayed.resumeProgress do
    throw (IO.userError "progress and control-character formatting")
  let piped : Layers := {loaded with streams := {interactive with stdoutTTY := false}}
  let quiet := Vnpm.CLI.Progress.finish piped (Vnpm.CLI.editorResult piped 0)
  unless piped.logColor && !piped.stdoutColor && !piped.showProgress && quiet.stderr.isEmpty do
    throw (IO.userError "stdout and stderr terminal detection")
  IO.println "Config editor argument and template tests passed."

end Tests.Editor
