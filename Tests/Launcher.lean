import Vnpm.CLI.Launcher

namespace Tests.Launcher

open Vnpm.CLI.Launcher Vnpm.Config

def run : IO Unit := do
  let home := "/app"
  let p : Paths := ⟨"/project","/prefix"⟩
  let direct := "/prefix/node_modules/vnpm"
  let unix := "/prefix/lib/node_modules/vnpm"
  unless select {} p home [unix,direct] == direct && select {} p home [unix] == unix &&
      select {} p home ["/prefix/lib/node_modules/npm"] == home do
    throw (IO.userError "prefix selection")
  for key in ["prefix", "userconfig", "globalconfig"] do
    let cfg := ({} : Layers).set .project {bindings := [(key,.text "/prefix")]}
    unless select cfg p home [direct,unix] == home do
      throw (IO.userError "project-selected launcher")
  unless executable home (program "npx") == "/app/bin/vnpx" &&
      executable home (program "invalid") == "/app/bin/vnpm" &&
      script "/src/.lake/build" ["/src"] == "/src/bin/npm-cli.js" &&
      script home [] == "/app/bin/vnpm" do throw (IO.userError "entry path")
  IO.println "Installed, standalone and source launcher selection passed."

end Tests.Launcher
