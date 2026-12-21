import Vnpm.Runtime.Builtin

namespace Tests.Builtin

open Vnpm Vnpm.Config Vnpm.Graph Vnpm.Install.Builtin

def run : IO Unit := do
  let root := "/home/demo/prefix/lib"
  let base := "/home/demo/prefix"
  let cfg := ({} : Layers).set .builtin {raw := some "# note\ntag=\u0024{HOME}\n"}
  let app := Node.create root "" (.obj [])
  let pkg := Json.obj [("name",.str "npm"),("version",.str "1.0.0")]
  let target := Node.create root "../../project" pkg
  let link := Node.create root slot pkg (some target.location)
  let .ok tree := Tree.build {global := true,root,home := "/home/demo"} [app,link,target] |
    throw (IO.userError "invalid link tree")
  unless payload cfg tree {} == some "tag=\u0024{HOME}\n" &&
      payload (cfg.set .cli {raw := some "tag=wanted"}) tree {} == some "tag=\u0024{HOME}\n" &&
      payload cfg tree {selected := some {}} == none &&
      payload {} tree {} == none && content "; comment only" == "\n" do
    throw (IO.userError "builtin data from selected install")
  let project := "/home/demo/project"
  let direct := root ++ "/" ++ slot
  unless target? base tree project [] == none &&
      target? base tree project [project] == some (project ++ "/npmrc") &&
      target? base tree direct [] == some (direct ++ "/npmrc") &&
      target? "/wrong" tree direct [] == none &&
      target? base tree "/tmp/alt" ["/tmp/alt"] == none do
    throw (IO.userError "global npmrc destination")

end Tests.Builtin
