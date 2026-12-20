import Vnpm.Proofs.Link

namespace Tests.Link

open Vnpm Config Install.Link

def run : IO Unit := do
  let cfg := Layers.set {} .defaults {bindings := [("save",.flag true), ("install-links",.flag true)]}
  let localCfg := config cfg false
  if save localCfg || localCfg.isGlobal || localCfg.flag "install-links" then
    throw (IO.userError "link defaults")
  let platform := {os := "linux",cpu := "x64" : Package.Platform.Environment}
  let settings := localSettings localCfg {host := platform,target := platform}
  if settings.save || settings.prune then throw (IO.userError "link default preservation")
  for key in ["save","save-optional","save-peer","save-dev","save-prod"] do
    let force := cfg.set .cli {bindings := [(key,.flag true),("install-links",.flag true)]}
    let localCfg := config force false
    unless save localCfg && !localCfg.flag "install-links" && (config force true).isGlobal do
      throw (IO.userError ("link configuration " ++ key))
  let raw := ["p@2","p@latest","./p","@s/q","x","x"]
  let .ok args := raw.mapM (Package.Spec.parse ⟨"/project","/home"⟩) |
    throw (IO.userError "parse link args")
  let wanted := (missing ["p","@s/q"] args).map (·.request.raw)
  if wanted != ["./p","x","x"] then throw (IO.userError "wrong global lookup")
  for name in ["","..","../p","@s/.git","@../..","a/b/c","/absolute"] do
    if (slot "/modules" name).isSome then throw (IO.userError ("unsafe global slot: " ++ name))
  unless slot "/modules" "@s/q" == some "/modules/@s/q" &&
      requested "/p" "/p" ["",".","p","./x/..","../q"] == ["p","../q"] &&
      access "/p" "/p/a" [] == .project && access "/p" "/pkg" [] == .readOnly &&
      access "/p" "/pkg" ["/pkg"] == .explicitRoot do throw (IO.userError "link authorization")
  IO.println "Link options, name matching and physical target boundaries passed."

end Tests.Link
