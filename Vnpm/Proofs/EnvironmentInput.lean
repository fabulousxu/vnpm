import Vnpm.CLI.Diagnostics
import Vnpm.Config.Export
import Vnpm.Proofs.Json

namespace Vnpm.Config

theorem envKey_none_iff (raw : String) :
    envKey? raw = none ↔ ¬ "npm_config_".toList <+: raw.toLower.toList := by
  simp [envKey?,guard,String.startsWith_string_iff]

theorem envKey_prefixed (pre key : String) (tag : pre.toLower = "npm_config_") :
    envKey? (pre ++ key) = some (importName key) := by
  have size : pre.toList.length = 11 := by
    have h := congrArg (fun s => s.toList.length) tag
    simp only [String.toLower,String.toList_map,List.length_map] at h
    exact h
  have rest : ((pre ++ key).drop 11).copy = key := by
    rw [← String.toList_inj,String.toList_copy_drop,String.toList_append,← size,List.drop_left]
  have ok : (pre ++ key).toLower.startsWith "npm_config_" := by
    rw [String.startsWith_string_iff,← tag]
    simp only [String.toLower,String.toList_map,String.toList_append,List.map_append]
    exact ⟨_,rfl⟩
  simp [envKey?,ok,rest,guard]

theorem envKey_some_iff (raw key : String) :
    envKey? raw = some key ↔
      ∃ pre rest : String, raw = pre ++ rest ∧ pre.toLower = "npm_config_" ∧ importName rest = key := by
  constructor
  · intro h
    have starts : raw.toLower.startsWith "npm_config_" := by
      apply String.startsWith_string_iff.mpr
      apply Classical.byContradiction
      intro no
      rw [(envKey_none_iff raw).mpr no] at h
      contradiction
    have pre : (raw.take 11).copy.toLower = "npm_config_" := by
      obtain ⟨xs,hxs⟩ := String.startsWith_string_iff.mp starts
      rw [← String.toList_inj,String.toLower,String.toList_map,String.toList_copy_take,
        List.map_take]
      rw [String.toLower,String.toList_map] at hxs
      rw [← hxs]
      exact List.take_left (l₁ := "npm_config_".toList) (l₂ := xs)
    have parts : raw = (raw.take 11).copy ++ (raw.drop 11).copy := by
      rw [← String.toList_inj,String.toList_append,String.toList_copy_drop,String.toList_copy_take,
        List.take_append_drop]
    exact ⟨_,_,parts,pre,by simpa [envKey?,starts,guard] using h⟩
  · rintro ⟨pre,rest,rfl,tag,rfl⟩
    exact envKey_prefixed _ _ tag

theorem envKey_scoped (pre path : String) (tag : pre.toLower = "npm_config_") :
    envKey? (pre ++ ("//" ++ path)) = some ("//" ++ path) := by
  have keep : ("//" ++ path).startsWith "//" := by
    rw [String.startsWith_string_iff,String.toList_append]
    exact ⟨_,rfl⟩
  rw [envKey_prefixed _ _ tag,importName,ite_eq_left keep]

theorem envKey_initial_underscore (pre rest : String) (tag : pre.toLower = "npm_config_") :
    envKey? (pre ++ ("_" ++ rest)) = some (JS.lower ("_" ++ rest.replace "_" "-")) := by
  have first : (("_" ++ rest).take 1).copy = "_" := by
    rw [← String.toList_inj,String.toList_copy_take,String.toList_append]
    exact List.take_left (l₁ := "_".toList) (l₂ := rest.toList)
  have suffix : (("_" ++ rest).drop 1).copy = rest := by
    rw [← String.toList_inj,String.toList_copy_drop,String.toList_append]
    exact List.drop_left (l₁ := "_".toList) (l₂ := rest.toList)
  have ordinary : ¬ ("_" ++ rest).startsWith "//" := by
    rw [String.startsWith_string_iff,String.toList_append]
    rintro ⟨xs,h⟩
    have impossible : some '/' = some '_' := congrArg List.head? h
    contradiction
  rw [envKey_prefixed _ _ tag,importName,ite_eq_right ordinary,first,suffix]

theorem envKey_export (name : String) :
    envKey? (Export.envName name) = some (importName (JS.lower (name.replace "-" "_"))) :=
  envKey_prefixed "npm_config_" (JS.lower (name.replace "-" "_")) (by
    rw [← String.toList_inj,String.toLower,String.toList_map]
    decide)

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

/-- A later differently spelled environment key can replace a value, but
    cannot move its property or create another copy. -/
theorem environment_normalized_last (env : Environment) (pre key value : String)
    (tag : pre.toLower = "npm_config_") (present : value.isEmpty = false) :
    (environmentFields (env ++ [(pre ++ key,value)])).lookup (importName key) = some (.str value) :=
  environment_last _ _ _ _ (envKey_prefixed _ _ tag) present

theorem environment_alias (env : Environment) (p q k l a b : String)
    (left : p.toLower = "npm_config_") (right : q.toLower = "npm_config_")
    (same : importName k = importName l) (ha : a.isEmpty = false) (hb : b.isEmpty = false) :
    let before := env ++ [(p ++ k,a)]
    let after := before ++ [(q ++ l,b)]
    (environmentFields after).lookup (importName k) = some (.str b) ∧
    (environmentFields after).map Prod.fst = (environmentFields before).map Prod.fst := by
  dsimp only
  rw [same]
  refine ⟨environment_normalized_last _ _ _ _ right hb,
    environment_alias_order _ _ _ _ (envKey_prefixed _ _ right) hb ?_⟩
  rw [← same]
  have found := environment_normalized_last env p k a left ha
  obtain ⟨_,_,parts,_⟩ := List.lookup_eq_some_iff.mp found
  simp [parts]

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
