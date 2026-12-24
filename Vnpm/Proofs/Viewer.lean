import Vnpm.Runtime.OpenUrl
import Vnpm.Commands.Help

namespace Vnpm.Runtime

open CLI Config

theorem viewer_success (cfg : Layers) (title program url : String) :
    viewerResult cfg title program url 0 = {} := by
  simp [viewerResult]

theorem viewer_fallback (cfg : Layers) (title program url : String) :
    viewerResult cfg title program url 127 = showURL cfg url title := by
  simp [viewerResult]

theorem help_fallback (cfg : Layers) (program url : String) :
    viewerResult cfg "help available at the following URL" program url 127 =
      Help.printURL (cfg.flag "json") url := by
  rw [viewer_fallback]
  unfold showURL Help.printURL
  split <;> rfl

theorem viewer_status (cfg : Layers) (title program url : String) (code : UInt32)
    (launched : code ≠ 127) :
    (viewerResult cfg title program url code).exitCode = code := by
  by_cases h : code = 0 <;> simp [viewerResult,launched,h]

theorem viewer_error (cfg : Layers) (title program url : String) (code : UInt32)
    (failed : code ≠ 0) (launched : code ≠ 127) :
    (viewerResult cfg title program url code).stderr =
      ScriptLog.line cfg "error" "code" (toString code) true ++
      ScriptLog.line cfg "error" "" "command failed" ++
      ScriptLog.line cfg "error" "command" ("sh -c " ++ program ++ " " ++ Lifecycle.quoteArg url) ++
      exitLog cfg := by
  simp [viewerResult,failed,launched]

theorem viewer_plain (cfg : Layers) (title program url : String) (code : UInt32)
    (plain : cfg.flag "json" = false) (launched : code ≠ 127) :
    (viewerResult cfg title program url code).stdout = "" := by
  by_cases h : code = 0 <;> simp [viewerResult,launched,h,plain]

end Vnpm.Runtime

namespace Vnpm.CLI.Argv

theorem browser_long (negated : Option Bool) (equals : Bool) (word : String)
    (long : word.startsWith "--") :
    (Pending.mk "browser" (some .browser) negated equals).consume? word =
      some (if JS.trim word == "null" then .null else .text (JS.trim word)) := by
  have ne : word.isEmpty = false := by
    cases h : word.isEmpty
    · rfl
    · have e : word = "" := by simpa using h
      subst word
      contradiction
  have a : word ≠ "true" := by rintro rfl; simp at long
  have b : word ≠ "false" := by rintro rfl; simp at long
  have c : word ≠ "null" := by rintro rfl; simp at long
  have same : (Config.Kind.browser == Config.Kind.browser) = true := rfl
  have diff : (Config.Kind.browser == Config.Kind.color) = false := rfl
  simp [Pending.consume?,Pending.isBool,Config.Kind.boolean,Config.Kind.nullable,a,b,c,ne,long,same,diff]
  split <;> rfl

end Vnpm.CLI.Argv
