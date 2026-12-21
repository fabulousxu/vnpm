import Vnpm.CLI.Launcher

namespace Tests.Launcher

open Vnpm.CLI.Launcher Vnpm.Config

def run : IO Unit := do
  for (name,raw,expected) in [("npm","1.2.3","1.2.3"),("npm","2.1.4-beta.2+linux","2.1.4-beta.2+linux"),
      ("vnpm","0.2.0","12.2.3"), ("npm","v1.2.3","12.2.3"), ("npm","1.2.03","12.2.3"),
      ("npm","1.2.3\n","12.2.3"), ("","9.9.9","12.2.3")] do
    let pkg := Vnpm.Json.obj [("name",.str name),("version",.str raw)]
    unless Vnpm.CLI.Launcher.version pkg == expected do throw (IO.userError "installed version")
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
