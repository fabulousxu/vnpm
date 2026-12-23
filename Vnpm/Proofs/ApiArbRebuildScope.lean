import Vnpm.Api.ArbRebuildScope
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbRebuildScope
open ArbDecision

theorem wire_skip (read : String → Bool) :
    follow read (rules.get "skip") =
      .bool (read "ignore" && read "noBins") := by
  change follow read (skip.encode id Json.bool) = _
  simp [skip,ArbNodeFlags.wire_any]

theorem wire_strict (read : String → Bool) :
    follow read (rules.get "strict") =
      .bool (read "strict" && read "enabled" && read "policy") := by
  change follow read (strict.encode id Json.bool) = _
  simp [strict,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem keep_root (read : String → Bool) :
    follow read (rules.get "keep") =
      .bool (read "member" || read "root") := by
  change follow read (keep.encode id Json.bool) = _
  simp [keep,ArbNodeFlags.wire_any]

theorem source_mode (read : String → Bool) :
    follow read (rules.get "source") = .str
      (if read "disabled" then "exclude" else if read "named" then "include" else "all") := by
  change follow read (source.encode id Json.str) = _
  cases a : read "disabled" <;> cases b : read "named" <;>
    simp [source,Tree.encode,follow,a,b]

theorem separate (read : String → Bool) :
    follow read (rules.get "bucket") = .str
      (if read "store" then "store" else if read "link" then "links" else "deps") := by
  change follow read (bucket.encode id Json.str) = _
  cases a : read "store" <;> cases b : read "link" <;>
    simp [bucket,Tree.encode,follow,a,b]

theorem store_first (read : String → Bool) (store : read "store") :
    bucket.trace read = ["store"] ∧ follow read (rules.get "bucket") = .str "store" := by
  simp [bucket,Tree.trace,store,separate]

def fields (x : Lifecycle.Build.Item) : String → Bool
  | "store" => x.storeLink
  | _ => x.node.isLink

theorem link_group (x : Lifecycle.Build.Item) :
    follow (fields x) (rules.get "bucket") = .str "links" ↔ x.link := by
  rw [separate]
  cases a : x.node.isLink <;> cases b : x.target.inStore <;>
    simp [fields,Lifecycle.Build.Item.link,Lifecycle.Build.Item.storeLink,a,b]

theorem script_order (links : Bool) :
    before links ++ after = Lifecycle.Build.events links ∧
    rules.get (if links then "links" else "deps") = .arr ((before links).map Json.str) ∧
    rules.get "after" = .arr (after.map Json.str) := by
  cases links <;> exact ⟨rfl,rfl,rfl⟩

theorem prepare_before_bins (links : Bool) :
    ("prepare" ∈ before links ↔ links) ∧ "prepare" ∉ after ∧ (before links ++ after).Nodup := by
  cases links <;> decide

end Vnpm.Api.ArbRebuildScope
