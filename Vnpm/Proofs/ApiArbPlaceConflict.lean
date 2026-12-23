import Vnpm.Api.ArbPlaceConflict
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbPlaceConflict
open ArbDecision Resolver

theorem source_kind (read : String → Bool) :
    follow read (rules.get "source") = .str
      (if read "workspace" || read "project" then "mine" else if read "peer" then "scan" else "no") := by
  change follow read (source.encode id Json.str) = _
  rw [ArbEdge.follow_correct source id Json.str read (by intro; rfl)]
  simp [source,ownership,ArbNodeFlags.alternatives_run,Tree.run]

theorem workspace_first (read : String → Bool) (yes : read "workspace" = true) :
    source.trace read = ["workspace"] := by
  simp [source,ownership,alternatives,requireAll,Tree.trace,yes]

theorem owner_kind (read : String → Bool) :
    follow read (rules.get "incoming") = .str
      (if read "peer" then "entries" else if read "workspace" || read "project" then "mine" else "next") := by
  change follow read (incoming.encode id Json.str) = _
  rw [ArbEdge.follow_correct incoming id Json.str read (by intro; rfl)]
  simp [incoming,ownership,Tree.run,ArbNodeFlags.alternatives_run]

theorem entry_mine (read : String → Bool) :
    follow read (rules.get "entry") =
      .bool (read "workspace" || read "project") := by
  change follow read (entry.encode id Json.bool) = _
  simp [entry,ArbNodeFlags.wire_any]

theorem conflict_children (read : String → Bool) :
    follow read (rules.get "witness") =
      .bool (read "self" && read "accepted") := by
  change follow read (witness.encode id Json.bool) = _
  simp [witness,ArbNodeFlags.wire_any]

theorem choice (read : String → Bool) :
    follow read (rules.get "select") = .str
      (if read "placed" then "placed"
       else if !read "force" && (read "mine" || read "strict") then "fail"
       else if read "self" then "self" else "warn") := by
  change follow read (select.encode id Json.str) = _
  rw [ArbEdge.follow_correct select id Json.str read (by intro; rfl)]
  cases h : read "force" <;> simp [select,Tree.run,ArbNodeFlags.alternatives_run,h]

def observations (trials : List Trial) (opts : Place.Options) (mine : Bool) : String → Bool
  | "placed" => (Place.best trials).isSome
  | "force" => opts.force
  | "mine" => mine
  | "strict" => opts.strict
  | "self" => (Place.bestSelf trials).isSome
  | _ => false

/-- The two JS references are the last full and last self success.
    Decode the wire action using the same trials as the CLI. -/
def interpret (trials : List Trial) : Json → Option (Except Unit (Option Trial))
  | .str "placed" => some (.ok (Place.best trials))
  | .str "self" => some (.ok (Place.bestSelf trials))
  | .str "warn" => some (.ok none)
  | .str "fail" => some (.error ())
  | _ => none

theorem cli_selection (trials : List Trial) (opts : Place.Options) (mine : Bool) :
    interpret trials (follow (observations trials opts mine) (rules.get "select")) =
      some (Place.select trials opts mine) := by
  rw [choice]
  cases b : Place.best trials with
  | some c => simp [observations,Place.select,b,interpret]
  | none =>
    cases h : !opts.force && (mine || opts.strict) <;>
      cases s : Place.bestSelf trials <;>
      simp [observations,Place.select,interpret,b,s,h]

theorem accepted_lazy (read : String → Bool) (placed : read "placed" = true) :
    select.trace read = ["placed"] := by simp [select,Tree.trace,placed]

theorem forced_lazy (read : String → Bool) (placed : read "placed" = false)
    (force : read "force" = true) :
    select.trace read = ["placed","force","self"] := by
  cases h : read "self" <;> simp [select,Tree.trace,placed,force,h]

end Vnpm.Api.ArbPlaceConflict
