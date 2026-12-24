import Vnpm.Commands.View
import Vnpm.Commands.Search
import Vnpm.Runtime.Exec
import Vnpm.Install.Command

namespace Tests.RegistryColors

open Vnpm Config

private def settings (out err : Bool) : Layers :=
  let cfg : Layers := {streams := ⟨out,err,none⟩}
  cfg.set .cli {bindings := [("color",.flag true)]}

def run : IO Unit := do
  -- test/lib/commands/{search,view}.js and lib/utils/display.js
  let stdout := settings true false
  let stderr := settings false true
  let pkg := Json.obj [("name",.str "p"), ("version",.str "1.2.3")]
  let data : Registry.View.Data := ⟨.obj [], [("1.2.3",pkg)]⟩
  let .ok plain := ViewCommand.render stderr ["name","version"] data 0 |
    throw (IO.userError "plain field projection")
  let .ok styled := ViewCommand.render stdout ["name","version"] data 0 |
    throw (IO.userError "terminal field projection")
  unless !plain.stdout.contains "\x1b[" && styled.stdout.contains "\x1b[32m'p'\x1b[39m" &&
      styled.stderr.isEmpty && plain.stderr.isEmpty do
    throw (IO.userError s!"view field coloring {repr plain.stdout} {repr styled.stdout}")
  unless (SearchCommand.output stdout ["p"] [pkg]).startsWith "\x1b[36mp\x1b[39m\n" &&
      (SearchCommand.output stderr ["p"] [pkg]).startsWith "p\n" do
    throw (IO.userError "matched search title color")
  let .error invalid := ViewCommand.render stderr [] data 0 |
    throw (IO.userError "missing dist-tags")
  unless invalid.exitCode == 1 && invalid.stderr.contains "\x1b[31merror\x1b[39m" &&
      invalid.stderr.contains "Cannot convert undefined or null to object" do
    throw (IO.userError "malformed view diagnostic")
  unless Install.Command.warning stdout "update" "a\nb" == "npm warn update a\nnpm warn update b\n" &&
      (Install.Command.warning stderr "update" "a\nb").contains "\x1b[94mupdate\x1b[39m b\n" do
    throw (IO.userError "installation warning uses stdout")
  let target : Runtime.ExecCommand.RunAt := ⟨"/a","/a","/a","/a",some "p",none⟩
  unless (Runtime.ExecCommand.banner stdout target).contains "\x1b[32mp\x1b[39m" &&
      !(Runtime.ExecCommand.banner stderr target).contains "\x1b[" do
    throw (IO.userError "exec banner color")
  IO.println "Registry and install output color tests passed."

end Tests.RegistryColors
