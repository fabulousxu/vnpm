import Vnpm.Doctor.Checks

namespace Vnpm.Doctor

structure Requirement where
  root : String
  own : Bool
  mask : Nat
  missingOk : Bool := false
  deriving Repr

def requirements (cfg : Config.Layers) (paths : Config.Paths) : Check → Option Requirement
  | .cachePermission => some ⟨cfg.string "cache", true, 4, false⟩
  | .localModules => some ⟨paths.modules false, true, 6, true⟩
  | .globalModules => some ⟨paths.modules true, false, 4, false⟩
  | .localBin => some ⟨paths.modules false ++ "/.bin", false, 7, true⟩
  | .globalBin => some ⟨paths.globalPrefix ++ "/bin", false, 1, false⟩
  | _ => none

def label (mask : Nat) : String :=
  let bits := [(4, "readable"), (2, "writable"), (1, "executable")]
  String.intercalate ", " ((bits.filter fun (b, _) => mask &&& b != 0).map Prod.snd)

structure Observation where
  missing : Bool := false
  statError : Bool := false
  owned : Bool := true
  denied : Bool := false
  readError : Bool := false
  entries : List String := []
  deriving Repr

structure Issue where
  level : String
  text : String
  deriving Repr, BEq

def issues (req : Requirement) (name : String) (seen : Observation) : List Issue := Id.run do
  if seen.statError || seen.missing then
    if req.missingOk && seen.missing then return []
    return [⟨"warn", "error getting info for " ++ name⟩]
  let owner := if req.own && !seen.owned then [Issue.mk "warn" ("should be owner of " ++ name)] else []
  if seen.denied then
    return owner ++ [⟨"error", "Missing permissions on " ++ name ++ " (expect: " ++ label req.mask ++ ")"⟩]
  if seen.readError then return owner ++ [⟨"warn", "error reading directory " ++ name⟩]
  return owner

def permission (req : Requirement) (problems : List Issue) : Outcome :=
  if problems.isEmpty then .ok ""
  else .error ("Check the permissions of files in " ++ req.root ++
    if req.own then " (should be owned by current user)" else "")

end Vnpm.Doctor
