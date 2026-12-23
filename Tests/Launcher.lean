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
  for name in ["", "npx", "npm", "Npx", "npx-cli.js", " npx", "npx "] do
    let cmd := program name
    let filename := if name == "npx" then "vnpx" else "vnpm"
    let use := fun path => path ++ "/bin/" ++ filename
    let valid : Candidate := ⟨unix, true, true, true, true⟩
    for mask in List.range 16 do
      let first : Candidate := ⟨direct, mask.testBit 0, mask.testBit 1, mask.testBit 2, mask.testBit 3⟩
      let ready := mask == 15 || (mask == 13 && name != "npx")
      let chosen := use (if ready then direct else unix)
      for order in [[first, valid], [valid, first], [valid, first, valid]] do
        unless target {} p home cmd order == chosen do
          throw (IO.userError "prefix layout precedence")
      let other := {valid with root := "/prefix/node_modules/other"}
      unless target {} p home cmd [other, first] == use (if ready then direct else home) &&
          target {} ⟨"/project", "relative"⟩ home cmd [valid, first] == use home do
        throw (IO.userError "ineligible launcher fallback")
      for key in ["prefix", "userconfig", "globalconfig"] do
        let cfg := ({} : Layers).set .project {bindings := [(key,.text "/prefix")]}
        unless target cfg p home cmd [first, valid] == use home do
          throw (IO.userError "untrusted configuration selected a launcher")
  IO.println "Installed, standalone and source launcher selection passed."

end Tests.Launcher
