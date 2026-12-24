import Vnpm.CLI.Diagnostics

namespace Vnpm.Config.Ini.Document

theorem absent (doc : Document) (miss : doc.entries.lookup "prefix" = none) :
    doc.declaredPrefix = false := by
  rw [declaredPrefix,miss]
  rfl

theorem boolean (doc : Document) (flag : Bool) (read : doc.entries.lookup "prefix" = some (.bool flag)) :
    doc.declaredPrefix = flag := by
  rw [declaredPrefix,read]
  rfl

theorem text (doc : Document) (raw : String) (read : doc.entries.lookup "prefix" = some (.str raw)) :
    doc.declaredPrefix = !raw.isEmpty := by
  rw [declaredPrefix,read]
  rfl

theorem null_value (doc : Document) (read : doc.entries.lookup "prefix" = some .null) :
    doc.declaredPrefix = false := by
  rw [declaredPrefix,read]
  rfl

end Vnpm.Config.Ini.Document

namespace Vnpm.Config

theorem Layer.prefix_iff (layer : Layer) (path : String) :
    layer.prefixMessage = some (.projectPrefix path) ↔
      layer.declaredPrefix = true ∧ layer.path = some path := by
  cases on : layer.declaredPrefix <;> cases p : layer.path <;>
    simp [Layer.prefixMessage,on,p,guard] <;> intro <;> contradiction

def LoadMessage.projectPath? : LoadMessage → Option String
  | .warning _ => none
  | .projectPrefix path => some path

/-- Deprecations or workspace warnings cannot create a prefix notice,
    nor can the project notice be duplicated by another source. -/
theorem prefix_paths (cfg : Layers) (env : Environment) (invalid : List String)
    (ignored : Option String) :
    (loadMessages cfg env invalid ignored).filterMap LoadMessage.projectPath? =
      if (cfg.atSource .project).declaredPrefix then (cfg.atSource .project).path.toList else [] := by
  have warnings (texts : List String) :
      (texts.map LoadMessage.warning).filterMap LoadMessage.projectPath? = [] := by
    induction texts with
    | nil => rfl
    | cons hd tl ih => simp [LoadMessage.projectPath?]
  simp only [loadMessages, List.filterMap_append, warnings, List.nil_append, List.append_nil]
  cases on : (cfg.atSource .project).declaredPrefix <;>
    cases p : (cfg.atSource .project).path <;>
      simp [Layer.prefixMessage,on,p,guard,LoadMessage.projectPath?] <;> intros <;> contradiction

theorem prefix_position (cfg : Layers) (env : Environment) (invalid : List String)
    (ignored : Option String) (path : String) (enabled : (cfg.atSource .project).declaredPrefix)
    (file : (cfg.atSource .project).path = some path) :
    let notes := fun src => deprecationWarnings (cfg.atSource src) env
    loadMessages cfg env invalid ignored =
      (notes .builtin ++ invalid ++ notes .cli ++ notes .env ++ ignored.toList).map LoadMessage.warning ++
      [.projectPrefix path] ++ (notes .project ++ notes .user ++ notes .global).map LoadMessage.warning := by
  have found := (Layer.prefix_iff _ path).mpr ⟨enabled,file⟩
  simp [loadMessages,found]

end Vnpm.Config

namespace Vnpm.CLI

open Config

theorem silent_prefix (cfg : Layers) (path : String) (quiet : cfg.string "loglevel" = "silent") :
    renderLoadMessage cfg (.projectPrefix path) = "" := by
  simp [renderLoadMessage,logLines,displayLevel,quiet]

end Vnpm.CLI
