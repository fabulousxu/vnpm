import Vnpm.Lifecycle.Prepare
import Vnpm.Config.Export

namespace Vnpm.Lifecycle.GitPrepare

open Config

def required (pkg : Json) : Bool :=
  Package.Update.truthy (pkg.get "workspaces") ||
    ["postinstall", "build", "preinstall", "install", "prepack", "prepare"].any
      (fun key => Package.Update.truthy ((pkg.get "scripts").get key))

/-- Grants identify the resolved Git source. A package cannot authorize
    preparation by claiming a registry name or a particular directory. -/
def subject (ctx : Package.Spec.Context) (resolved : String) : ScriptIdentity.Subject :=
  {ctx, rootReal := ctx.base, path := "", realpath := "", registry := false
   edges := [], resolved}

def granted (access : Prepare.Policy) (resolved : String) : Bool :=
  access.bypass || AllowScripts.verdict (subject access.ctx resolved) access.entries == some true

inductive Action where
  | skip
  | install (trail : List String)
  | directory
  | overflow
  deriving BEq, Repr

def history (env : Environment) : List String :=
  (((env.lookup "_PACOTE_NO_PREPARE_").getD "").splitOn "\n").filter (!·.isEmpty)

def plan (access : Prepare.Policy) (resolved : String) (pkg : Json) (seen : List String) : Action :=
  if access.ignore || !required pkg || !granted access resolved then .skip
  else if seen.contains resolved then .directory
  else if seen.length ≥ 32 then .overflow
  else .install (seen ++ [resolved])

def installEnv (base : Environment) (trail : List String) : Environment :=
  Environment.set base "_PACOTE_NO_PREPARE_" (String.intercalate "\n" trail)

/-- These are arguments to a native vnpm child. Do not inherit an outer
    global installation, preview, omission of development deps, or audit. -/
def options (cfg : Layers) : List String :=
  ["install", "--force", "--cache=" ++ cfg.string "cache",
   "--prefer-offline=" ++ toString (cfg.flag "prefer-offline"),
   "--prefer-online=" ++ toString (cfg.flag "prefer-online"),
   "--offline=" ++ toString (cfg.flag "offline")] ++
  (if (cfg.string "before").isEmpty then [] else ["--before=" ++ cfg.string "before"]) ++
  ["--no-progress","--no-save","--no-audit","--include=dev","--include=peer","--include=optional",
   "--no-package-lock-only","--no-dry-run","--global=false"]

end Vnpm.Lifecycle.GitPrepare
