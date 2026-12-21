import Vnpm.Proofs.ArboristAudit
import Vnpm.Proofs.AuditGraph
import Vnpm.Runtime.TreeAudit

namespace Vnpm.Arborist.AuditReport

open Audit

theorem top_member (xs : List Evidence) (e : Evidence) :
    e ∈ top xs ↔ e ∈ xs ∧ e.tops ≠ [] := by
  simp [top]

theorem no_invented_entry (xs : List Evidence) (e : Evidence) :
    Line.entry e ∈ lines xs ↔ e ∈ xs := by
  simp only [lines]
  split <;> simp [top_member] <;> grind

theorem heading_iff (xs : List Evidence) :
    Line.heading ∈ lines xs ↔ ∃ e ∈ xs, e.tops ≠ [] := by
  have h : top xs ≠ [] ↔ ∃ e ∈ xs, e.tops ≠ [] := by
    rw [Ne,List.eq_nil_iff_forall_not_mem]
    simp [top_member]
  rw [← h]
  simp only [lines]
  split <;> simp_all

theorem entry_count (xs : List Evidence) :
    (lines xs).length = xs.length + (top xs).length + (if (top xs).isEmpty then 0 else 1) := by
  unfold lines
  split <;> simp_all <;> omega

theorem location_root (s : String) (notMarker : s ≠ "#ROOT") :
    location s = "#ROOT" ↔ s = "" := by
  simp [location,notMarker]

theorem nodes_source (e : Evidence) (values : List Json)
    (h : ("nodes",Json.arr values) ∈ fields e) :
    values = e.nodes.reverse.map (Json.str ∘ node) := by
  unfold fields at h
  split at h <;> simpa using h

theorem top_field (e : Evidence) :
    (∃ v, ("topNodes",v) ∈ fields e) ↔ e.tops ≠ [] := by
  unfold fields
  split <;> simp_all

theorem no_link_target {t : Graph.Tree} {ws : List String} {cfg : Config.Layers} {s : Bulk.Scope}
    (ok : scope t ws cfg = .ok s) (link n : Graph.Node) (known : link ∈ t.all)
    (points : link.link = some n.location) : s.accepts n = false :=
  Bulk.excludes_target ok link n known points

end Vnpm.Arborist.AuditReport

namespace Vnpm.Runtime.AuditClient

open Audit Registry.Http

variable {m : Type → Type} [Monad m] {α : Type} (base : String) (enable offline : Bool)
    (s : Bulk.Scope) (send : Request → ByteArray → m α)

theorem report_submitted :
    submitted (reportPayload enable offline s) = true ↔ enable = true ∧ offline = false ∧
      s.tree.nodes.size > 1 ∧ (Bulk.payload s).fields ≠ [] := by
  cases enable
  · simp [reportPayload,submitted]
  · simp [reportPayload,submitted_iff]

theorem report_absent (h : submitted (reportPayload enable offline s) = false) :
    Bulk.query enable offline base s send = pure none := by
  cases enable
  · exact Bulk.no_request _ _ _ _ _ (.inl rfl)
  · exact unsubmitted base offline s send h

theorem report_body (body : Json) (h : reportPayload enable offline s = some body)
    (active : submitted (reportPayload enable offline s) = true) :
    Bulk.query enable offline base s send =
      (do let answer ← send (Bulk.request base) body.render.toUTF8; pure (some answer)) := by
  cases enable
  · contradiction
  · exact submitted_body base offline s send body h active

end Vnpm.Runtime.AuditClient

namespace Vnpm.Runtime.TreeAudit

open Audit

theorem only_inventory (groups : Bulk.Groups) (entries : Json.Fields)
    (accepted : inScope groups entries = true) (name : String) (source : Json)
    (known : (name,source) ∈ entries) : name ∈ groups := by
  have ok := List.all_eq_true.mp accepted (name,source) known
  obtain ⟨req, found⟩ := Option.isSome_iff_exists.mp ok
  exact (AuditGraph.request_scope _ _ req found).1

theorem reject_mixed (groups : Bulk.Groups) (entries : Json.Fields)
    (name : String) (source : Json) (known : (name,source) ∈ entries)
    (foreignName : name ∉ groups) : inScope groups entries = false := by
  apply Bool.eq_false_iff.mpr
  exact fun h => foreignName (only_inventory groups entries h name source known)

end Vnpm.Runtime.TreeAudit
