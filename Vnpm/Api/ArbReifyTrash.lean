import Vnpm.Api.ArbReifyExtract

namespace Vnpm.Api.ArbReifyTrash
open ArbDecision ArbReifyPath ArbReifyExtract

def warn := anyOf [["failed"]]

def rules : Json := .obj [
  ("timer",.str "reify:trash"), ("title",.str "cleanup"),
  ("message",.str "Failed to remove some directories"), ("warn",warn.encode id Json.bool)]

/-- Only a package slot can be a recursive removal. A bin shim may be
    unlinked but must never act as authority to delete a directory. -/
def target (original : String) : Except Error Bool :=
  if ArbReifyLink.slot original then .ok true
  else if entry original && binFile (container original) original then .ok false
  else .error outside

/-- The host resolves a retirement through the private map of moves.
    Validate both paths and require the same immediate parent. -/
def allowed (original path : String) :=
  path == original || (pair original path &&
    (original.splitOn "/").dropLast == (path.splitOn "/").dropLast &&
    ((path.splitOn "/").getLast?.getD "").startsWith ".")

def remove (original path : String) : Except Error Bool :=
  if allowed original path then target original else .error outside

/-- Sparse preparation may have moved a single non-directory that
    occupied a scope, store or package name. It cannot authorize a tree. -/
def obstacle (original path : String) : Result :=
  if path != original && allowed original path then .ok (.bool false)
  else .error outside

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "obstacle",.str original,.str path] => obstacle original path
  | .arr [.str original,.str path] => (remove original path).map Json.bool
  | _ => .error invalid

end Vnpm.Api.ArbReifyTrash
