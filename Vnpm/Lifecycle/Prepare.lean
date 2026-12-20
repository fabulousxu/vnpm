import Vnpm.Lifecycle.AllowScripts
import Vnpm.Config.Input

namespace Vnpm.Lifecycle.Prepare

open Config ScriptIdentity

/-- Directory packing has a different source from a later build in
    node_modules. Match only the directory that will be used as cwd,
    never the name, version or _resolved declared in its manifest. -/
def subject (ctx : Package.Spec.Context) (path : String) : Subject :=
  {ctx, rootReal := ctx.base, path, realpath := path, registry := false
   edges := [], resolved := "file:" ++ path}

structure Policy where
  ctx : Package.Spec.Context
  entries : Json.Fields := []
  ignore : Bool := false
  bypass : Bool := false
  direct : List String := []

def policy (cfg : Layers) (ctx : Package.Spec.Context) (entries : Json.Fields)
    (direct : List String := []) : Policy :=
  {ctx,entries,direct,ignore := cfg.flag "ignore-scripts",bypass := cfg.flag "dangerously-allow-all-scripts"}

def explicitDirs (ctx : Package.Spec.Context) (dir : String) (args : List String) : List String :=
  dir :: args.filterMap fun raw => do
    let spec ← (Package.Spec.parse ctx raw).toOption
    let .path file := spec.source | none
    guard (!file.archive)
    return file.fetch

def allowed (p : Policy) (path : String) : Bool :=
  !p.ignore && (p.bypass ||
    (AllowScripts.verdict (subject p.ctx path) p.entries).getD (p.direct.contains path))

def command (p : Policy) (path : String) (pkg : Json) : Option Json := do
  guard (allowed p path)
  let cmd ← (pkg.get "scripts").get? "prepare"
  guard (Package.Update.truthy cmd)
  return cmd

def env (path : String) (integrity : Option String) : Environment :=
  [("npm_package_resolved",path),("npm_package_integrity",integrity.getD "null")]

end Vnpm.Lifecycle.Prepare
