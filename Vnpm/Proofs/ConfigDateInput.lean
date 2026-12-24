import Vnpm.Commands.Config

namespace Vnpm.Config.Validation

theorem invalid_date_message (source : String) (why : ValidationMessage) :
    (invalidEvents "before" (.invalidDate none) source why).head? =
       some [.text "invalid config", .text "before=null", .text ("set in " ++ source)] := by
  simp [invalidEvents, Value.json, Json.render]
  rfl

theorem rejected_finite_json (iso : String) :
    (Value.invalidDate (some iso)).json = .str iso ∧
    (Value.invalidDate (some iso)).render = iso := by
  exact ⟨rfl,rfl⟩

theorem date_view_once (layer : Layer) :
    dateView (dateView layer) = dateView layer := by
  cases h : layer.dateItems with
  | none => simp [dateView,h]
  | some pair => rcases pair with ⟨xs,vs⟩; simp [dateView,h]

theorem date_view_raw (layer : Layer) :
    (dateView layer).raw = layer.raw ∧ (dateView layer).path = layer.path := by
  cases h : layer.dateItems <;> simp [dateView,h]

theorem date_view_replace (layer : Layer) (slots : List (Option Json)) (dates : List Value)
    (before after : Bindings) (prepared : layer.dateItems = some (.sequence slots,dates))
    (keys : layer.bindings = before ++ ("before",.sequence slots) :: after) :
    (dateView layer).bindings =
      (dateView {layer with bindings := before}).bindings ++
      dates.reverse.map (fun v => ("before",v)) ++
      (dateView {layer with bindings := after}).bindings := by
  simp [dateView,prepared,keys,List.append_assoc,Value.slots?]

theorem date_view_other (layer : Layer) (key : String) (other : key ≠ "before")
    (v : Value) (xs : Bindings) (keys : layer.bindings = (key,v) :: xs) :
    (dateView layer).bindings = (key,v) :: (dateView {layer with bindings := xs}).bindings := by
  cases h : layer.dateItems <;> simp [dateView,h,keys,other]

theorem date_view_overwritten (layer : Layer) (s : String) (xs : Bindings)
    (keys : layer.bindings = ("before",.text s) :: xs) :
    (dateView layer).bindings = ("before",.text s) :: (dateView {layer with bindings := xs}).bindings := by
  cases h : layer.dateItems <;> simp [dateView,h,keys,Value.slots?]

end Vnpm.Config.Validation

namespace Vnpm.ConfigCommand

theorem raw_array_no_date (slots : List (Option Json)) :
    dateSlots false (.sequence slots) = none := by rfl

theorem date_array_null (slots : List (Option Json)) :
    dateSlots true (.sequence (some .null :: slots)) =
      (dateSlots true (.sequence slots)).map (none :: ·) := by
  simp [dateSlots,List.mapM_cons]
  generalize (List.mapM (m := Option) (β := Option Int) _ slots) = result
  cases result <;> rfl

theorem date_array_invalid (s : String) (slots : List (Option Json))
    (invalid : Registry.ReleaseTime.millis s = none) :
    dateSlots true (.sequence (some (.str s) :: slots)) = none := by
  simp [dateSlots,List.mapM_cons,invalid]

end Vnpm.ConfigCommand

namespace Vnpm.Runtime

theorem local_dates_length (times : List (Option Int)) (reply : List Json) (texts : List String)
    (ok : localDateSlots times reply = some texts) :
    texts.length = times.length ∧ reply.length = times.length := by
  induction times generalizing reply texts with
  | nil =>
    cases reply <;> simp [localDateSlots] at ok
    simp [ok]
  | cons x xs ih =>
    cases reply with
    | nil => cases x <;> contradiction
    | cons v vs =>
      cases x <;> cases v <;> simp [localDateSlots] at ok
      all_goals
        obtain ⟨ys,accepted,rfl⟩ := ok
        simpa using ih vs ys accepted

theorem local_dates_null (times : List (Option Int)) (reply : List Json) :
    localDateSlots (none :: times) (.null :: reply) =
      (localDateSlots times reply).map ("" :: ·) := by rfl

theorem local_dates_mismatch (time : Int) (text : String) (times : List (Option Int)) (reply : List Json) :
    localDateSlots (none :: times) (.str text :: reply) = none ∧
    localDateSlots (some time :: times) (.null :: reply) = none := by
  exact ⟨rfl,rfl⟩

end Vnpm.Runtime
