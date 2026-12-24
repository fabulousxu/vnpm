import Vnpm.Proofs.Config
import Vnpm.Proofs.ExportOrder

namespace Vnpm.Config.Agent

theorem refresh_iff (cfg : Layers) (src : Source) :
    refresh cfg src = true ↔
      cfg.read src "user-agent" ≠ none ∨ cfg.read src "workspace" ≠ none ∨
        cfg.read src "workspaces" ≠ none := by
  simp [refresh, Option.isSome_iff_ne_none]

/-- A sequential account of flat option evaluation. The current version
    and the version seen by the last callback are different registers. -/
structure State where
  current : Option (Source × Value) := none
  captured : Option (Source × Value) := none

def update (cfg : Layers) (s : State) (src : Source) : State :=
  let current := ((cfg.read src "npm-version").map (fun v => (src,v))).or s.current
  let recalc := (cfg.read src "user-agent").isSome ||
    (cfg.read src "workspace").isSome || (cfg.read src "workspaces").isSome
  ⟨current, if recalc then current else s.captured⟩

theorem sequential (cfg : Layers) (order : List Source) :
    let endState := order.reverse.foldl (update cfg) {}
    endState.current = cfg.selectFrom "npm-version" order ∧
      endState.captured = visibleVersion cfg order := by
  induction order with
  | nil => exact ⟨rfl,rfl⟩
  | cons src rest ih =>
    obtain ⟨current,captured⟩ := ih
    have recalc : ((cfg.read src "user-agent").isSome ||
        (cfg.read src "workspace").isSome || (cfg.read src "workspaces").isSome) =
        refresh cfg src := by simp [refresh, Bool.or_assoc]
    rw [List.reverse_cons,List.foldl_append,List.foldl_cons,List.foldl_nil]
    simp only [update,current,captured,recalc,visibleVersion,List.dropWhile_cons]
    cases r : refresh cfg src <;> cases v : cfg.read src "npm-version" <;>
      simp [v, Layers.selectFrom]

theorem triggering_layer (cfg : Layers) (above below : List Source) (s : Source)
    (notUpdated : ∀ t ∈ above, refresh cfg t = false) (active : refresh cfg s) :
    visibleVersion cfg (above ++ s :: below) = cfg.selectFrom "npm-version" (s :: below) := by
  induction above with
  | nil => simp [visibleVersion,active]
  | cons t ts ih =>
    simp only [List.cons_append, visibleVersion, List.dropWhile_cons,
      notUpdated t (by simp), Bool.not_false, ↓reduceIte]
    exact ih fun _ h => notUpdated _ (.tail t h)

theorem callback_exists {cfg : Layers} {order : List Source} {origin : Source} {v : Value}
    (chosen : visibleVersion cfg order = some (origin,v)) :
    ∃ above s below, order = above ++ s :: below ∧
      (∀ t ∈ above, refresh cfg t = false) ∧ refresh cfg s ∧
      cfg.selectFrom "npm-version" (s :: below) = some (origin,v) := by
  induction order with
  | nil => contradiction
  | cons t ts ih =>
    cases h : refresh cfg t with
    | true =>
      exact ⟨[],t,ts,rfl,by simp,h,by simpa [visibleVersion,h] using chosen⟩
    | false =>
      obtain ⟨a,s,b,eq,none,active,found⟩ := ih (by simpa [visibleVersion,h] using chosen)
      exact ⟨t :: a,s,b,by simp [eq],by simpa [h] using none,active,found⟩

theorem origin_iff (cfg : Layers) (order : List Source) (src : Source) (v : Value) :
    visibleVersion cfg order = some (src,v) ↔
    cfg.read src "npm-version" = some v ∧
    ∃ above s below higher lower, order = above ++ s :: below ∧
      (∀ t ∈ above, refresh cfg t = false) ∧ refresh cfg s ∧
      s :: below = higher ++ src :: lower ∧
      ∀ t ∈ higher, cfg.read t "npm-version" = none := by
  constructor
  · intro chosen
    obtain ⟨a,s,b,eq,idle,active,selected⟩ := callback_exists chosen
    obtain ⟨found,h,l,order,absent⟩ := Layers.select_sound selected
    exact ⟨found,a,s,b,h,l,eq,idle,active,order,absent⟩
  · rintro ⟨found,a,s,b,h,l,rfl,idle,active,eq,absent⟩
    rw [triggering_layer cfg a b s idle active,eq]
    exact Layers.select_complete h l found absent

theorem no_callback (cfg : Layers) (order : List Source)
    (inactive : ∀ t ∈ order, refresh cfg t = false) : visibleVersion cfg order = none := by
  cases h : visibleVersion cfg order with
  | none => rfl
  | some p =>
    obtain ⟨src,v⟩ := p
    obtain ⟨a,s,b,eq,_,active,_⟩ := callback_exists h
    rw [inactive s (by simp [eq])] at active
    contradiction

theorem cli_refresh (cfg : Layers) (trigger : refresh cfg .cli) :
    visibleVersion cfg priority = cfg.find "npm-version" := by
  simp [visibleVersion,Layers.find,priority,trigger]

theorem defaults_only (cfg : Layers) (installed : String)
    (version : cfg.read .defaults "npm-version" = some (.text installed))
    (userAgent : cfg.read .defaults "user-agent" ≠ none)
    (noHigher : ∀ src, src ≠ .defaults → refresh cfg src = false) :
    npmVersion cfg = installed := by
  have trigger : refresh cfg .defaults := (refresh_iff _ _).mpr (.inl userAgent)
  have eq := triggering_layer cfg [.cli,.env,.project,.user,.global,.builtin] [] .defaults
    (fun t ht => noHigher t (by intro h; subst t; simp at ht)) trigger
  unfold npmVersion
  change (((visibleVersion cfg
    ([.cli,.env,.project,.user,.global,.builtin] ++ [.defaults])).map Prod.snd).getD .undefined).render = _
  rw [eq, Layers.selectFrom, version]
  rfl

end Vnpm.Config.Agent

namespace Vnpm.Lifecycle

open Config

theorem command_agent (ctx : Context) (snapshot cfg : Layers) (paths : Paths)
    (bin cmd : String) (platform : Platform) (ci : String) :
    let state := priority.reverse.foldl (Agent.update cfg) {}
    (commandEnv ctx snapshot cfg paths bin cmd platform ci).lookup "npm_config_user_agent" =
      some (Agent.render (cfg.string "user-agent") (Agent.variables ("v" ++ platform.node)
        ((state.captured.map Prod.snd).getD .undefined).render platform.os platform.arch
        (Workspaces.requested cfg) ci)) := by
  rw [(command_values ctx snapshot cfg paths bin cmd platform ci).2.1]
  simp only [(Agent.sequential cfg priority).2]
  rfl

end Vnpm.Lifecycle
