import Vnpm.Proofs.IniLayer
import Vnpm.Proofs.Config
import Vnpm.Proofs.Json

namespace Vnpm.Config.Edit

def Destination.consistent (d : Destination) : Prop := d.isGlobal = true → d.target = .text "global"

theorem Destination.step_consistent (d : Destination) (ok : d.consistent) (k : String) (v : Value) :
    (d.step k v).consistent := by
  unfold step
  split
  · split <;> simp [consistent]
  · split
    · split <;> simp [consistent]
    · exact ok

theorem Destination.layer_consistent (d : Destination) (ok : d.consistent) (layer : Layer) :
    (d.layer layer).consistent := by
  unfold Destination.layer
  generalize layer.bindings.reverse = xs
  induction xs generalizing d with
  | nil => exact ok
  | cons p xs ih => exact ih _ (d.step_consistent ok p.1 p.2)

theorem destination_consistent (cfg : Layers) : (destination cfg).consistent := by
  suffices h : ∀ (sources : List Source) (d : Destination), d.consistent →
      (sources.foldl (fun acc src => acc.layer (cfg.atSource src)) d).consistent from
    h priority.reverse {} (by simp [Destination.consistent])
  intro sources
  induction sources with
  | nil => exact fun _ ok => ok
  | cons s ss ih => exact fun d ok => ih _ (d.layer_consistent ok _)

theorem Destination.global_sticky (d : Destination) (v : Value) (flag : d.isGlobal) :
    (d.step "location" v).target = .text "global" := by
  simp [step, flag]

theorem Destination.global_clear (d : Destination) (v : Value) (off : v.truthy = false) :
    (d.step "global" v).target = d.target ∧ (d.step "global" v).isGlobal = false := by
  simp [step, off]

theorem file_iff (v : Value) (loc : Location) :
    file? v = some loc ↔ v = .text loc.source.label := by
  cases v <;> cases loc <;> simp [file?, Location.source, Source.label]
  all_goals split <;> simp_all

theorem file_nonFile_disjoint (v : Value) (loc : Location) (valid : file? v = some loc) :
    nonFile? v = none := by
  rw [(file_iff v loc).mp valid]
  cases loc <;> rfl

theorem global_file (cfg : Layers) (global : (destination cfg).isGlobal) :
    file? (destination cfg).target = some .global := by
  rw [destination_consistent cfg global]
  rfl

end Vnpm.Config.Edit

namespace Vnpm.Config

theorem Value.slot_undefined_iff (v : Value) : v.slot = none ↔ v = .undefined := by
  simp [slot]

theorem Value.sequence_slot (xs : List (Option Json)) (i : Nat) :
    ((Value.sequence xs).values[i]? = some .undefined) ↔ xs[i]? = some none := by
  simp only [values, List.getElem?_map]
  cases xs[i]? with
  | none => simp
  | some slot =>
    cases slot with
    | none => simp [ofSlot]
    | some j => cases j <;> simp [ofSlot, ofJson, array]

theorem Value.json_sequence_undefined (xs : List (Option Json)) (i : Nat)
    (h : (Value.sequence xs).values[i]? = some .undefined) :
    (Value.sequence xs).json.items[i]? = some .null := by
  simp [Value.json, Json.items, Value.jsonItems, (sequence_slot xs i).mp h]

theorem Layers.hidden_undefined (cfg : Layers) (key : String) (src : Source)
    (higher lower : List Source) (order : priority = higher ++ src :: lower)
    (unset : cfg.read src key = some .undefined) (absent : ∀ s ∈ higher, cfg.read s key = none)
    (scalar : (kinds.lookup key).any Kind.multiple = false) :
    cfg.get key = some .undefined ∧ cfg.render key = "undefined" ∧
    ∀ v, (key,v) ∉ cfg.publicJson.fields := by
  have found : cfg.find key = some (src, .undefined) :=
    (find_iff cfg key src _).mpr ⟨unset, higher, lower, order, absent⟩
  have chosen : cfg.get key = some .undefined := by simp [get, found]
  refine ⟨chosen, by simp [render, chosen, scalar, Value.render], ?_⟩
  intro v mem
  obtain ⟨k, member, repr⟩ := List.mem_filterMap.mp (Json.object_member mem)
  have equal : k = key := by
    cases h : cfg.find k <;> simp [h] at repr
    exact repr.1
  subst k
  simp [publicKeys, undefinedField, chosen, scalar] at member

end Vnpm.Config

namespace Vnpm.ConfigCommand

open Config

theorem mutate_invalid_target (loaded : Runtime.Loaded) (op : Edit.Operation)
    (wrong : Edit.file? (Edit.destination loaded.config).target = none) :
    mutate loaded op = invalidTarget loaded (Edit.destination loaded.config).target op := by
  simp [mutate, wrong]

end Vnpm.ConfigCommand
