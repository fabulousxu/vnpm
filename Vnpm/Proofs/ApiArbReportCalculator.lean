import Vnpm.Api.ArbReportCalculator

namespace Vnpm.Api.ArbReportCalculator
open Audit

theorem reuse_iff (hit : Bool) :
    (start hit).head? = some .memo ↔ hit = true := by cases hit <;> decide

theorem join_reads (hit : Bool) :
    .load ∈ start hit ↔ start hit = [.disk,.document,.load] := by cases hit <;> simp [start]

theorem no_duplicate (hit changed : Bool) : ((start hit) ++ finish changed).Nodup := by
  cases hit <;> cases changed <;> decide

theorem save_iff (changed : Bool) :
    .save ∈ finish changed ↔ changed = true := by cases changed <;> simp [finish]

theorem finish_once (changed : Bool) :
    (finish changed).getLast? = some .finish ∧ (finish changed).count .finish = 1 := by
  cases changed <;> decide

theorem wire_join (hit : Bool) :
    plan (.arr [.str "start",.bool hit]) = .ok (.arr [.str "cache:get",.str "packument",.str "load"]) ↔
      hit = false := by
  cases hit <;> simp [plan,steps,start,Step.text]

theorem wire_write (changed : Bool) :
    plan (.arr [.str "finish",.bool changed]) = .ok (.arr [.str "cache:put",.str "finish"]) ↔
      changed = true := by
  cases changed <;> simp [plan,steps,finish,Step.text]

theorem labels (name source id : String) :
    plan (.arr [.str "times",.str name,.str source,.str id]) =
      .ok (.obj [("load",.str ("metavuln:load:" ++ Advisory.cacheKey name source)),
        ("read",.str ("metavuln:cache:get:" ++ Advisory.cacheKey name id)),
        ("write",.str ("metavuln:cache:put:" ++ Advisory.cacheKey name id)),
        ("document",.str ("metavuln:packument:" ++ name))]) := by rfl

theorem load_key (name a b : String) :
    timer (Advisory.cacheKey name a) .load = timer (Advisory.cacheKey name b) .load ↔ a = b := by
  simp [timer,Advisory.cacheKey]

end Vnpm.Api.ArbReportCalculator
