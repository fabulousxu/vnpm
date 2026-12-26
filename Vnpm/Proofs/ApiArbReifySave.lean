import Vnpm.Api.ArbReifySave
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbReifySave
open ArbDecision Install Package

/-- Interpret the exact serialized plan evaluated by arb-decision.cjs.
    Each observation is made at the point the preceding action has finished. -/
def requestActions (wire : Json) (read : String → Bool) : List String :=
  ((follow read wire).get "steps").items.filterMap fun guard =>
    match follow read guard with
    | .str action => some action
    | _ => none

theorem wire_requests (read : String → Bool) :
    requestActions (rules.get "requests") read =
      if read "all" then ["all"] else
        (if read "added" then ["added"] else []) ++
        (if read "named" then ["named"] else []) ++ ["explicit"] := by
  change requestActions requestPlan read = _
  cases ha : read "all" <;> cases hb : read "added" <;> cases hn : read "named" <;>
    simp [requestActions, requestPlan, requests, encodeRequests, Tree.encode, follow,
      Json.get, Json.get?, Json.fields, Json.items, ha, hb, hn]

theorem all_only (read : String → Bool) (all : read "all") :
    requests.trace read = ["all"] ∧
    (requests.run read).flatMap (·.trace read) = [] ∧
    requestActions (rules.get "requests") read = ["all"] := by
  simp [wire_requests, requests, Tree.trace, Tree.run, all]

theorem selective_order (read : String → Bool) (someOnly : read "all" = false) :
    requests.trace read ++ (requests.run read).flatMap (·.trace read) =
      ["all","added","named"] := by
  cases ha : read "added" <;> cases hn : read "named" <;>
    simp [requests, Tree.trace, Tree.run, someOnly, ha, hn]

theorem wire_proceed (read : String → Bool) :
    follow read (rules.get "proceed") =
      .bool (read "requested" && read "local" && read "write") := by
  change follow read (proceed.encode id Json.bool) = _
  simp [proceed,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem wire_edit (read : String → Bool) :
    follow read (rules.get "edit") =
      .bool (read "present" && read "top") := by
  change follow read (edit.encode id Json.bool) = _
  simp [edit,ArbNodeFlags.wire_any]

theorem wire_direct (read : String → Bool) :
    follow read (rules.get "direct") =
      .bool (read "notRoot" && read "parent" && read "atRoot" && read "named" && read "mutable") := by
  change follow read (direct.encode id Json.bool) = _
  simp [direct,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem wire_drop (read : String → Bool) :
    follow read (rules.get "drop") =
      .bool (read "prod" && read "optional") := by
  change follow read (drop.encode id Json.bool) = _
  simp [drop,ArbNodeFlags.wire_any]

theorem wire_format (read : String → Bool) :
    follow read (rules.get "formatting") =
      .bool (read "enabled" && read "indent") := by
  change follow read (formatting.encode id Json.bool) = _
  simp [formatting,ArbNodeFlags.wire_any]

theorem wire_mirror (read : String → Bool) :
    follow read (rules.get "mirror") =
      .bool (read "declared" && (read "primary" || read "local" || read "disjoint")) := by
  change follow read (mirror.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  change Json.bool (mirror.run read) = _
  cases h : read "declared" <;> simp [mirror,Tree.run,h,ArbNodeFlags.anyOf_run,Bool.or_assoc]

theorem short_local (read : String → Bool) (localFile : read "local") :
    "disjoint" ∉ mirror.trace read ∧ follow read (rules.get "mirror") = .bool (read "declared") := by
  cases h : read "declared" <;> cases k : read "primary" <;>
    simp [wire_mirror,h,k,localFile,mirror,anyOf,alternatives,requireAll,Tree.trace]

theorem wire_source (read : String → Bool) :
    follow read (rules.get "source") = .str (
      if read "registry" then "registry" else if read "hosted" then
        if read "https" then "https" else "shortcut"
      else if read "local" then
        if read "workspace" then "version" else "file"
      else "original") := by
  change follow read (source.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  change Json.str (source.run read) = _
  simp [source,Tree.run]

theorem lock_policy (p : Save.Policy) (ordinary : p.command ≠ "ci") :
    let read := fun key : String => if key == "requested" then p.save || p.updated
      else if key == "local" then !p.globalMode else !p.dry
    (follow read (rules.get "proceed") = .bool true ∧ p.useLock = true) ↔ p.lock = true := by
  simp [wire_proceed,Save.Policy.lock,Save.Policy.project,ordinary,and_comm,and_assoc]

theorem pin_agrees (t : Graph.Tree) (n : Graph.Node) :
    Save.pinned t n = (t.edgesIn n.location).any (fun e => exact e.spec n.version) := by
  cases h : SemVer.Range.parse n.version with
  | some v => simp [Save.pinned,h,exact]
  | none => simp [Save.pinned,h,exact]

theorem bad_version (spec ver : String) (bad : SemVer.Range.parse ver = none) :
    plan (.arr [.str "exact",.str spec,.str ver]) = .ok (.bool false) := by
  simp [plan,exact,bad]

theorem no_widen (pre ver raw name : String) (proposed requested : SemVer.Range)
    (specific : raw ≠ "*") (old : SemVer.Range.parse raw true = some requested)
    (candidate : SemVer.Range.parse (Dependencies.preferred pre ver) true = some proposed)
    (wider : proposed.subset requested = false) :
    plan (.arr [.str "registry",.str pre,.str ver,.str raw,.str name,.str name,.bool true]) =
      .ok (.str raw) := by
  simp [plan,Save.registrySpec,Dependencies.savedRange,specific,old,candidate,wider]

theorem exact_alias (pre ver raw name pkg : String) (alias : name ≠ pkg) :
    plan (.arr [.str "registry",.str pre,.str ver,.str raw,.str name,.str pkg,.bool false]) =
      .ok (.str ("npm:" ++ pkg ++ "@" ++ Dependencies.preferred pre ver)) := by
  simp [plan,Save.registrySpec,Dependencies.savedRange,alias]

theorem wire_manifest (original pkg : Json.Fields) (result : Json) :
    plan (.arr [.str "manifest",.obj original,.obj pkg]) = .ok result ↔
      NameOrder.printable (Update.dependencyNames (.obj pkg)) = true ∧
        Save.manifest (.obj original) (.obj pkg) = result := by
  simp only [plan,checked,Save.checkedManifest]
  split <;> simp_all

theorem wire_ranked (original pkg : Json.Fields) (reply result : Json) :
    plan (.arr [.str "manifest",.obj original,.obj pkg,reply]) = .ok result ↔
      ∃ table, NameOrder.table? (Update.dependencyNames (.obj pkg)) reply = some table ∧
        Save.checkedManifest (some table) (.obj original) (.obj pkg) = some result := by
  cases ht : NameOrder.table? (Update.dependencyNames (.obj pkg)) reply with
  | none => simp [plan,ranked,ht]
  | some table =>
    cases hs : Save.checkedManifest (some table) (.obj original) (.obj pkg) <;>
      simp [plan,ranked,checked,ht,hs]

end Vnpm.Api.ArbReifySave
