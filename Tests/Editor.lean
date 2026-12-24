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
  for cp in [9,10,11,12,13,32,160,0x1680,0x2000,0x2001,0x2002,0x2003,0x2004,0x2005,
      0x2006,0x2007,0x2008,0x2009,0x200a,0x2028,0x2029,0x202f,0x205f,0x3000,0xfeff] do
    let gap := String.singleton (Char.ofNat cp)
    let input := "view" ++ gap ++ gap ++ "--flag" ++ gap ++ "'a b'" ++ gap ++ "c\\d"
    unless Editor.invocation input path ==
        some ⟨"view",["--flag","'a","b'","c\\d",path]⟩ &&
        (Editor.invocation (gap ++ gap) path).isNone do
      throw (IO.userError s!"editor separator {cp}")
  for cp in [0x180e,0x200b,0x85] do
    let token := "a" ++ String.singleton (Char.ofNat cp) ++ "b"
    unless Editor.invocation ("view " ++ token) path == some ⟨"view",[token,path]⟩ do
      throw (IO.userError s!"literal editor argument {cp}")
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
