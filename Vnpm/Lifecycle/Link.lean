import Vnpm.Lifecycle.Reify

namespace Vnpm.Lifecycle.Link

/-- A bare npm link exports the current project. A named link may first
    install missing packages into the user prefix, then link them locally. -/
inductive Phase where
  | exportProject (owners : List String)
  | installGlobal
  | linkLocal
  deriving Repr

def resolvePolicy (bare strict : Bool) := !bare || strict

/-- Preserve the configured workspace order, then append any additional
    physical spellings in the same order. -/
def ownerPaths (paths resolved : List String) := (paths ++ resolved).eraseDups

/-- The project policy is frozen before either named-link reification.
    Bare links consult it only for strict review. -/
def access (phase : Phase) (policy : AllowScripts.Resolution) : Reify.Access :=
  match phase with
  | .exportProject owners => {review := some policy.entries,owners}
  | .installGlobal => {grants := policy,preflight := true,report := false}
  | .linkLocal => {grants := policy}

end Vnpm.Lifecycle.Link
