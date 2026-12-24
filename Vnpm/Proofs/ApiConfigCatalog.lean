import Vnpm.Api.ConfigCatalog

namespace Vnpm.Api.ConfigCatalog

open Config

theorem terminal_iff (a b : Bool) (term : Option String) :
    terminal a b term = true ↔ a = true ∧ b = true ∧ term ≠ some "dumb" := by
  simp [terminal,OutputStreams.progressCapable,and_assoc]

theorem progress_iff (h : Host) :
    progress h = true ↔ h.ci = false ∧ h.stdoutTTY = true ∧ h.stderrTTY = true ∧
      h.env.lookup "TERM" ≠ some "dumb" := by
  simp [progress,OutputStreams.progressDefault,OutputStreams.progressCapable,and_assoc]

theorem ci_disabled (h : Host) (ci : h.ci = true) (raw : Value) :
    rawValue h "progress" raw = .bool false := by
  change Json.bool (progress h) = _
  simp [progress,OutputStreams.progressDefault,ci]

theorem posix_cache (h : Host) (platform : h.windows = false) :
    cache h = "~/.npm" := by simp [cache,cacheDefault,platform]

theorem windows_cache (h : Host) (platform : h.windows = true) (dir : String)
    (setting : h.env.lookup "LOCALAPPDATA" = some dir) (present : dir ≠ "") :
    cache h = dir ++ "/npm-cache" := by
  simp [cache,cacheDefault,platform,envFirst,setting,present]

theorem editor_first (h : Host) (editor : String) (found : h.env.lookup "EDITOR" = some editor)
    (nonempty : editor ≠ "") (raw : Value) :
    rawValue h "editor" raw = .str editor := by
  simp [rawValue,environmentDefault,envFirst,found,nonempty]

theorem omit_production (h : Host) (raw : Value) :
    rawValue h "omit" raw =
      if h.env.lookup "NODE_ENV" == some "production" then .arr [.str "dev"] else .arr [] := by
  by_cases prod : h.env.lookup "NODE_ENV" = some "production" <;>
    simp [rawValue,environmentDefault,prod,Value.json]

theorem gyp_path (h : Host) (raw : Value) :
    rawValue h "node-gyp" raw = .str h.gyp := by rfl

theorem reject_env (key : String) (val : Json) (outside : key ∉ allowedEnv) :
    pair (key,val) = none := by
  simp [pair,outside,guard]

theorem pair_ok (key val : String) (present : key ∈ allowedEnv) :
    pair (key,.str val) = some (key,val) := by
  simp [pair,present,guard,Json.string?]

end Vnpm.Api.ConfigCatalog
