import Vnpm.CLI.Diagnostics
import Vnpm.Proofs.Json

namespace Vnpm.Config

theorem environment_empty (env : Environment) (name : String) :
    environmentFields (env ++ [(name,"")]) = environmentFields env := by
  simp [environmentFields,environmentEntry,guard]

theorem environment_last (env : Environment) (name key value : String)
    (valid : envKey? name = some key) (present : value.isEmpty = false) :
    (environmentFields (env ++ [(name,value)])).lookup key = some (.str value) := by
  simp [environmentFields,Json.object_lookup,environmentEntry,valid,present,guard]

theorem environment_alias_order (env : Environment) (name key value : String)
    (valid : envKey? name = some key) (present : value.isEmpty = false)
    (seen : key ∈ (environmentFields env).map Prod.fst) :
    (environmentFields (env ++ [(name,value)])).map Prod.fst =
      (environmentFields env).map Prod.fst := by
  rw [environmentFields,Json.object_mem] at seen
  have tag : environmentEntry (name,value) = some (key,.str value) := by
    simp [environmentEntry,guard,valid,present]
  simp only [environmentFields,List.filterMap_append,List.filterMap_cons,tag,List.filterMap_nil,
    Json.object_keys,Json.objectIndex_order,Json.firstKeys_snoc,ite_eq_left seen]

theorem environment_no_duplicates (env : Environment) :
    ((environmentFields env).map Prod.fst).Nodup := Json.object_unique _

theorem interpolated_last (env : Environment) (entries : Json.Fields) (name : String) (value : Json) :
    (expandedFields env (entries ++ [(name,value)])).lookup (interpolate env name) = some value := by
  simp [expandedFields,Json.object_lookup]

theorem interpolated_no_duplicates (env : Environment) (entries : Json.Fields) :
    ((expandedFields env entries).map Prod.fst).Nodup := Json.object_unique _

theorem environment_declared (ctx : Context) :
    (environmentLayer ctx).declaredKeys = some ((environmentFields ctx.env).map Prod.fst) ∧
    ((environmentFields ctx.env).map Prod.fst).Nodup := ⟨rfl,environment_no_duplicates _⟩

theorem environment_binding (ctx : Context) (key : String) (v : Value)
    (mem : (key,v) ∈ (environmentLayer ctx).bindings) :
    ∃ raw, (key,raw) ∈ expandedFields ctx.env (environmentFields ctx.env) ∧
      ∃ item ∈ environmentItems key (raw.string?.getD ""), field ctx key (.text item) = v := by
  simp only [environmentLayer,environmentFrom,List.mem_reverse,List.mem_flatMap,List.mem_map] at mem
  obtain ⟨⟨name,raw⟩,found,item,read,h⟩ := mem
  simp only [Prod.mk.injEq] at h
  obtain ⟨rfl,result⟩ := h
  exact ⟨raw,found,item,read,result⟩

theorem deprecation_all_names (layer : Layer) (env : Environment) (names : List String)
    (declared : layer.declaredKeys = some names) :
    (layer.deprecationKeys env).length = names.length ∧
      ∀ key, key ∈ layer.deprecationKeys env ↔ ∃ name ∈ names, interpolate env name = key := by
  simp [Layer.deprecationKeys,declared]

theorem list_split (key value : String) (many : (kinds.lookup key).any Kind.multiple = true) :
    environmentItems key value = (JS.trim value).splitOn "\n\n" := by
  simp [environmentItems,many,splitFieldList]

theorem scalar_no_split (key value : String) (one : (kinds.lookup key).any Kind.multiple = false) :
    environmentItems key value = [value] := by simp [environmentItems,one]

theorem repeated_null_json (key : String) (src : Source)
    (source : src = .cli ∨ src = .env) (many : (kinds.lookup key).any Kind.multiple = true) :
    Layer.asJson {bindings := [(key,.null)]} key src = .arr [.null] := by
  rcases source with rfl | rfl <;> simp +decide [Layer.asJson,Layer.scalarList,repeatedList,many]

theorem env_null_items (cfg : Layers) (key : String)
    (many : (kinds.lookup key).any Kind.multiple = true) (found : cfg.find key = some (.env,.null)) :
    cfg.render key = String.intercalate "," ((cfg.values key).map fun v =>
      if v == .null || v == .undefined then "" else v.render) := by
  simp +decide [Layers.render,found,Layer.scalarList,repeatedList,many]

theorem file_null_scalar (cfg : Layers) (src : Source) (key : String)
    (file : src ∈ [Source.builtin,.project,.user,.global])
    (found : cfg.find key = some (src,.null)) : cfg.render key = "null" := by
  cases src <;> simp +decide [Layers.render,found,Layer.scalarList,repeatedList] at *

end Vnpm.Config

namespace Vnpm.CLI

open Config

theorem unknown_declared_only (cfg : Layers) (src : Source) (keys : List String)
    (declared : (cfg.atSource src).declaredKeys = some keys) (key : String)
    (reported : key ∈ unknown cfg src) : key ∈ keys := by
  simpa [declared] using (List.mem_filter.mp reported).1

end Vnpm.CLI
