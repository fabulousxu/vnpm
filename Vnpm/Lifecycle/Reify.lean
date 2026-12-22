import Vnpm.Lifecycle.Build

namespace Vnpm.Lifecycle.Reify

open Config Graph

/-- Execution grants and strict review policy differ for implicit updates.
    A project approval supplied solely for review cannot enable execution. -/
structure Access where
  grants : AllowScripts.Resolution := {}
  review : Option Json.Fields := none
  owners : List String := []
  preflight : Bool := false
  oneOff : Bool := false
  report : Bool := true

def Access.build (a : Access) (cfg : Layers) (payload : List String := []) : Build.Settings :=
  {Build.settings cfg a.grants.entries with
    payload, reviewOnly := a.review, owners := a.owners, trustWorkspace := !a.oneOff}

def Access.options (a : Access) (cfg : Layers) (inert : Locations := {}) : Review.Options :=
  {entries := a.grants.entries, ignore := cfg.flag "ignore-scripts", inert
   bypass := cfg.flag "dangerously-allow-all-scripts", skipExtraneous := true}

def regular (cmd : String) : Bool :=
  ["install","ci","update","uninstall","dedupe","find-dupes","prune"].contains cmd

def explicit (cmd : String) (policy : AllowScripts.Resolution) : Access :=
  {grants := policy, preflight := ["install","ci","update"].contains cmd}

def cacheAccess (policy : AllowScripts.Resolution) : Access :=
  {grants := policy, preflight := true, oneOff := true, report := false}

def strict (cfg : Layers) : Bool :=
  cfg.flag "strict-allow-scripts" && !cfg.flag "ignore-scripts" &&
    !cfg.flag "dangerously-allow-all-scripts"

/-- An archive may explicitly signal an install hook even when its
    registry record omitted the marker. Otherwise normal hydration decides
    which hooks can actually run. Only strict review sees this extra signal.
    The archive cannot grant
    a new identity or append commands to the execution queue. -/
def Access.evidence (a : Access) (o : Build.Settings) (pkg : String → Option Json)
    (x : Build.Item) : Option Build.Item := do
  guard (a.oneOff && o.strict && !o.ignore && !o.bypass && !x.node.isLink)
  let data ← pkg x.node.location
  guard (Package.Update.truthy (data.get "hasInstallScript"))
  return {x with target := Build.remember x.target (data.get "scripts")}

def changes := ["predependencies","dependencies","postdependencies"]

def root (dry globalMode ignore changed : Bool) (pkg : Json) : Json.Fields :=
  if dry || globalMode || ignore || !changed then []
  else changes.filterMap fun event => do
    let command ← (pkg.get "scripts").get? event
    guard (Package.Update.truthy command)
    return (event,command)

/-- A synthetic cache manifest records dependencies, never the caller's
    own project commands. Approval of a package cannot authorize its parent. -/
def Access.hooks (a : Access) (dry globalMode ignore changed : Bool) (pkg : Json) : Json.Fields :=
  if a.oneOff then [] else root dry globalMode ignore changed pkg

end Vnpm.Lifecycle.Reify
