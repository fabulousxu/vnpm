import Vnpm.Config.DependencyRules
import Vnpm.Config.Validation

namespace Vnpm.Config.Dependencies

open DependencyRules

structure Selection where
  includeTypes : List Value
  omitTypes : List Value
  deriving BEq, Repr

/-- Explicit inclusion takes precedence, independent of option order. -/
def select (included excluded : List Value) : Selection :=
  ⟨included.eraseDups, excluded.eraseDups.filter (!included.contains ·)⟩

def matchesRule (c : Condition) (v : Value) : Bool :=
  match c.check with
  | .prod => ["prod", "production"].contains v.render
  | .dev => v.render.startsWith "dev"
  | .truthy => v.truthy
  | .yes => v == .flag true
  | .no => v == .flag false

inductive Action where
  | push (side : Side) (value : Value)
  | fail (message : String)
  deriving Repr, DecidableEq

def action (cfg : Layers) (kind : String) (c : Condition) : Option Action :=
  let v := (cfg.get c.key).getD .undefined
  if (c.check == .prod || c.check == .dev) && v.noPrimitive then
    some (.fail Validation.conversionError)
  else if matchesRule c v then some (.push c.side (.text kind))
  else none

def actions (cfg : Layers) : List Action :=
  groups.filterMap fun (kind,cs) => cs.findSome? (action cfg kind)

def additions (side : Side) (steps : List Action) : List Value :=
  steps.filterMap fun
    | .push target value => if target == side then some value else none
    | .fail _ => none

/-- A bare boolean or null from INI, or a CLI option whose name was
    expanded after nopt, can reach the flattener as a scalar. -/
def fileScalar (cfg : Layers) (key : String) : Option Value := do
  let (src,v) ← cfg.find key
  guard ([Source.builtin, .global, .user, .project].contains src || (cfg.atSource src).scalarList src key)
  match v with
  | .flag _ | .null | .undefined | .record .. | .number _ | .infinity | .negativeInfinity => return v
  | _ => none

def inputs (cfg : Layers) (key : String) : List Value :=
  if (fileScalar cfg key).isSome then [] else cfg.values key

def combine (cfg : Layers) (steps : List Action) : Selection :=
  select (inputs cfg "include" ++ additions .includeType steps)
    (inputs cfg "omit" ++ additions .omitType steps)

def resolve (cfg : Layers) : Selection := combine cfg (actions cfg)

/-- JS first falls back to [] for falsy scalar values. Truthy scalars
    can fail on push, on Set construction or while filtering omissions. -/
def nonArray (cfg : Layers) (key : String) : Option String := do
  let v ← fileScalar cfg key
  guard v.truthy
  return match v with
    | .flag true => "boolean true"
    | .number _ | .infinity | .negativeInfinity => "number " ++ v.render
    | _ => "object"

def actionError (cfg : Layers) : Action → Option String
  | .fail why => some why
  | .push side _ => do
    let key := if side == .includeType then "include" else "omit"
    guard (nonArray cfg key).isSome
    return key ++ ".push is not a function"

def iterableError (kind : String) : String :=
  kind ++ " is not iterable (cannot read property Symbol(Symbol.iterator))"

def failure (cfg : Layers) (steps : List Action) : Option String := Id.run do
  if let some why := steps.findSome? (actionError cfg) then return some why
  if let some kind := nonArray cfg "omit" then return some (iterableError kind)
  if let some kind := nonArray cfg "include" then
    if !(inputs cfg "omit" ++ additions .omitType steps).isEmpty then
      return some "include.includes is not a function"
    return some (iterableError kind)
  return none

/-- npm assigns onto the source object. Existing keys keep their first
    position, new names appear after the source's own keys. -/
def assign (layer : Layer) (key : String) (value : Value) : Layer :=
  let bindings := layer.bindings.reverse
  let before := bindings.takeWhile (·.1 != key)
  let after := (bindings.drop before.length).filter (·.1 != key)
  { layer with bindings := (before ++ [(key,value)] ++ after).reverse }

def setList (layer : Layer) (key : String) (values : List Value) : Layer :=
  assign layer key (Value.fromValues values)

/-- buildOmitList appends to an inherited array before rebinding that
    key on the child. A long listing exposes every append on the owner,
    including the duplicate dev when both also and dev are enabled. -/
def pushInherited (cfg : Layers) (child : Source) (key : String) (added : List Value) : Layers :=
  match cfg.find key with
  | none => cfg
  | some (owner,_) =>
    if owner == child || added.isEmpty then cfg
    else cfg.set owner (setList (cfg.atSource owner) key (inputs cfg key ++ added))

def install (cfg : Layers) (src : Source) (layer : Layer) (steps : List Action) : Layers :=
  let choice := combine cfg steps
  let parent := pushInherited cfg src "omit" (additions .omitType steps)
  let parent := pushInherited parent src "include" (additions .includeType steps)
  let next := setList (setList layer "omit" choice.omitTypes) "include" choice.includeTypes
  {parent.set src next with
    productionEnv := cfg.productionEnv || choice.omitTypes.contains (.text "dev")}

/-- Only the keys originally present in this layer run flatteners.
    Lookup still sees earlier sources. Assignment mutates this source,
    never the raw INI text or the environment snapshot. -/
def projection (cfg : Layers) (key : String) : Option (String × Value) :=
  let active := (cfg.get key).any Value.truthy
  match key with
  | "global-style" => if active then some ("install-strategy", .text "shallow") else none
  | "legacy-bundling" => if active then some ("install-strategy", .text "nested") else none
  | "otp" => if active then some ("auth-type", .text "legacy") else none
  | "save-exact" | "save-prefix" =>
    some ("save-prefix", if (cfg.get "save-exact").any Value.truthy then .text ""
                         else (cfg.get "save-prefix").getD .undefined)
  | _ => none

/-- Replay writes in key order, including the pair of list assignments
    at the first dependency option. The values of those lists were
    already computed with the inherited arrays by install. -/
def projectKey (cfg : Layers) (prepared : Layer) (layer : Layer) (key : String) : Layer :=
  if ("omit" :: triggers).contains key then
    let take := fun name => (prepared.bindings.lookup name).getD .undefined
    assign (assign layer "omit" (take "omit")) "include" (take "include")
  else match projection cfg key with
    | none => layer
    | some (name,value) => assign layer name value

def project (cfg : Layers) (layer prepared : Layer) (keys : List String) : Layer :=
  if keys.any (fun k => (projection cfg k).isSome) then
    keys.foldl (projectKey cfg prepared) layer
  else prepared

/-- The value supplied to the user-agent flattener must support
    String.replace. A workspace option refreshes this same template. -/
def agentFailure : Value → Option String
  | .text _ => none
  | .null => some "Cannot read properties of null (reading 'replace')"
  | .undefined => some "Cannot read properties of undefined (reading 'replace')"
  | _ => some "value.replace is not a function"

def methodFailure (method : String) (v : Value) : SetupIssue :=
  .plain <| if v == .null || v == .undefined then
              s!"Cannot read properties of {v.render} (reading '{method}')"
            else s!"obj[key].{method} is not a function"

/-- Flatteners use unvalidated file values. Only an age and a date in
    the same source suppress the age-to-cutoff conversion. -/
def fieldFailure (cfg : Layers) (keys : List String) (key : String) : Option SetupIssue := do
  let v ← cfg.get key
  match key with
  | "cache" =>
    guard (!(v matches .text _))
    return .pathType "path" v
  | "cafile" =>
    guard v.truthy
    if v matches .text _ then
      let (src,_) ← cfg.find key
      (cfg.atSource src).caFileIssue
    else return if v.noPrimitive then .plain Validation.conversionError else .pathType "path" v true
  | "min-release-age-exclude" =>
    -- The flattener invokes String on every present element before
    -- nopt can validate it. Scalars fail on the method lookup instead.
    if v.slots?.isSome then
      guard v.noPrimitive
      return .plain Validation.conversionError
    else
      let raw ← fileScalar cfg key
      return methodFailure "flatMap" raw
  | "searchexclude" =>
    guard (!(v matches .text _))
    return methodFailure "toLowerCase" v
  | "noproxy" =>
    guard (v.slots?.isSome && v.noPrimitive)
    return .plain Validation.conversionError
  | "scope" | "cache-min" | "cache-max" | "lockfile-version" | "min-release-age" =>
    guard (v.noPrimitive && !(key == "min-release-age" && keys.contains "before"))
    return .plain Validation.conversionError
  | _ => none

def optionFailure (cfg : Layers) (keys : List String) (template deps : Option String)
    (key : String) : Option SetupIssue :=
  if ["workspace", "workspaces", "user-agent"].contains key then template.map SetupIssue.plain
  else if ("omit" :: triggers).contains key then deps.map SetupIssue.plain
  else fieldFailure cfg keys key

/-- npm visits each layer in insertion order. An error in a lower layer
    stops the flatteners even if a later source overrides that field. -/
def sourceFailure (cfg : Layers) (steps : List Action) (keys : List String) : Option SetupIssue :=
  keys.findSome? (optionFailure cfg keys ((cfg.get "user-agent").bind agentFailure) (failure cfg steps))

/-- A source which mentions an omission-related option gets its own lists.
    Lower-priority, already flattened sources supply its inherited values.
    Retain the first error while loading the remaining configuration so the
    CLI can choose its output mode even for a failure in the global file. -/
def applySource (cfg : Layers) (src : Source) (layer : Layer) : Layers := Id.run do
  let current := cfg.set src layer
  if cfg.flattenFailure.isSome || src == .defaults then return current
  let keys := layer.keys
  let needsDeps := keys.any (("omit" :: triggers).contains ·)
  let steps := if needsDeps then actions current else []
  if let some why := sourceFailure current steps keys then
    return {current with flattenFailure := some why.message, flattenCode := why.code}
  let prepared := if needsDeps then install current src layer steps else current
  return prepared.set src (project current layer (prepared.atSource src) keys)

def flatten (cfg : Layers) : Layers :=
  let result := priority.reverse.foldl (fun cur src => applySource cur src (cfg.atSource src)) {}
  {cfg with atSource := result.atSource, flattenFailure := result.flattenFailure
            flattenCode := result.flattenCode, productionEnv := result.productionEnv}

end Vnpm.Config.Dependencies
