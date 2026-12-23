import Vnpm.Api.ArbScriptPolicy
import Vnpm.Proofs.ApiArbNodeFlags
import Vnpm.Proofs.AllowScripts

namespace Vnpm.Api.ArbScriptPolicy
open ArbDecision Lifecycle Package

theorem eligible (read : String → Bool) :
    follow read (rules.get "eligibility") =
      .bool (read "outside" && read "present" && read "object") := by
  change follow read (eligibility.encode id Json.bool) = _
  simp [eligibility,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem candidate_name (read : String → Bool) :
    follow read (rules.get "candidate") =
      .bool (read "registry" && read "identity" && read "name") := by
  change follow read (candidate.encode id Json.bool) = _
  simp [candidate,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem remote_match (read : String → Bool) :
    follow read (rules.get "remote") =
      .bool (read "fetched" || read "saved") := by
  change follow read (remote.encode id Json.bool) = _
  simp [remote,ArbNodeFlags.wire_any]

theorem local_match (read : String → Bool) :
    follow read (rules.get "local") =
      .bool (read "saved" || read "fetched" || read "absolute") := by
  change follow read (localPath.encode id Json.bool) = _
  simp [localPath,ArbNodeFlags.wire_any,Bool.or_assoc]

theorem pinned_unknown (v : SemVer.Version) (spec : String) :
    compare (.version v) spec none = .null := by
  simp [compare,ScriptIdentity.unknown_pinned]

theorem set_unknown (r : SemVer.Range) (spec : String)
    (exact : ScriptIdentity.exact spec) (named : ScriptIdentity.bare spec = false) :
    compare (.range r) spec none = .null := by
  simp [compare,ScriptIdentity.unknown_set r spec exact named]

theorem bare_name (r : SemVer.Range) (spec : String) (v : Option String)
    (h : ScriptIdentity.bare spec) : compare (.range r) spec v = .bool true := by
  simp [compare,ScriptIdentity.accepts,h]

theorem tagged (tag spec : String) (v : Option String) :
    compare (.tag tag) spec v = .bool false := by rfl

theorem denial (matches' : List Bool) :
    decideMatches matches' = some false ↔ false ∈ matches' := by
  simp [decideMatches]

theorem allow (outcomes : List Bool) :
    decideMatches outcomes = some true ↔ false ∉ outcomes ∧ true ∈ outcomes := by
  simp [decideMatches]
  grind

theorem permutation {xs ys : List Bool} (p : xs.Perm ys) :
    decideMatches xs = decideMatches ys := by
  simp [decideMatches,p.mem_iff]

def project (s : ScriptIdentity.Subject) (entry : String × Json) : Option Bool :=
  match entry.2 with
  | .bool b => if ScriptIdentity.matchesKey s entry.1 (!b) then some b else none
  | _ => none

theorem project_hit (s : ScriptIdentity.Subject) (e : String × Json) (b : Bool) :
    project s e = some b ↔ AllowScripts.hit s (!b) e = true := by
  cases hx : e.2 <;> simp [project,AllowScripts.hit,hx]
  grind

theorem hits (s : ScriptIdentity.Subject) (entries : Json.Fields) (b : Bool) :
    (entries.filterMap (project s)).contains b = entries.any (AllowScripts.hit s (!b)) := by
  apply Bool.eq_iff_iff.mpr
  simp only [List.contains_iff_mem,List.mem_filterMap,List.any_eq_true,project_hit]

theorem verdict_agrees (s : ScriptIdentity.Subject) (entries : Json.Fields) (h : s.bundled = false) :
    decideMatches (entries.filterMap (project s)) = AllowScripts.verdict s entries := by
  simp only [decideMatches,hits,AllowScripts.verdict,h,Bool.false_eq_true,↓reduceIte,
    Bool.not_false,Bool.not_true]

theorem decode_hits (outcomes : List Bool) :
    (outcomes.map Json.bool).mapM boolean = some outcomes := by
  induction outcomes with
  | nil => rfl
  | cons x xs ih => simp [List.mapM_cons,boolean,ih]

theorem wire_verdict (outcomes : List Bool) :
    plan (.arr [.str "verdict",.arr (outcomes.map Json.bool)]) =
      .ok (((decideMatches outcomes).map Json.bool).getD .null) := by
  simp only [plan,decode_hits]
  rfl

theorem wire_denial (outcomes : List Bool) (h : false ∈ outcomes) :
    plan (.arr [.str "verdict",.arr (outcomes.map Json.bool)]) = .ok (.bool false) := by
  rw [wire_verdict,(denial _).mpr h]
  rfl

end Vnpm.Api.ArbScriptPolicy
