import Vnpm.Config.Display

namespace Vnpm.Config.Dependencies

structure Selection where
  includeTypes : List Value
  omitTypes : List Value
  deriving BEq, Repr

/-- Explicit inclusion takes precedence, independent of option order. -/
def select (included excluded : List Value) : Selection :=
  ⟨included.eraseDups, excluded.eraseDups.filter (!included.contains ·)⟩

def resolve (cfg : Layers) : Selection := Id.run do
  let mut included := cfg.values "include"
  let mut excluded := cfg.values "omit"
  if ["prod", "production"].contains (cfg.string "only") || cfg.flag "production" then
    excluded := excluded ++ [.text "dev"]
  else if cfg.get "production" == some (.flag false) then included := included ++ [.text "dev"]
  if (cfg.string "also").startsWith "dev" || cfg.flag "dev" then
    included := included ++ [.text "dev"]
  if cfg.get "optional" == some (.flag false) then excluded := excluded ++ [.text "optional"]
  else if cfg.flag "optional" then included := included ++ [.text "optional"]
  return select included excluded

private def setList (layer : Layer) (key : String) (values : List Value) : Layer :=
  let values := if values.isEmpty then [Value.emptyList] else values
  let bindings := layer.bindings.reverse
  let before := bindings.takeWhile (·.1 != key)
  let after := (bindings.drop before.length).filter (·.1 != key)
  { layer with bindings := (before ++ values.map (key, ·) ++ after).reverse }

/-- buildOmitList constructs a Set from both inputs during flattening,
    before any command gets a chance to validate the option types. -/
def invalidCollection (cfg : Layers) : Bool :=
  priority.any fun src => ["omit", "include"].any fun key =>
    (cfg.read src key).any fun v => v matches .record ..

/-- A source which mentions an omission-related option gets its own lists.
    Lower-priority, already flattened sources supply its inherited values. -/
def flatten (cfg : Layers) : Layers := Id.run do
  let triggers := ["omit", "include", "only", "also", "production", "dev", "optional"]
  let mut result : Layers := {}
  for src in priority.reverse do
    let layer := cfg.atSource src
    result := result.set src layer
    if src != .defaults && layer.keys.any (triggers.contains ·) then
      let choice := resolve result
      let next := setList (setList layer "omit" choice.omitTypes) "include" choice.includeTypes
      result := result.set src next
  return {cfg with atSource := result.atSource}

end Vnpm.Config.Dependencies
