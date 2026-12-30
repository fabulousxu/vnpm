import Vnpm.Data.JsonEq
import Vnpm.Data.Inspect

namespace Vnpm.Config

/-- How a key consumes argv. Domain checks (enumerations, paths, etc.) follow scanning. -/
inductive Kind where
  | switch | nullableSwitch | color | browser
  | text | nullableText | path | nullablePath | number | nullableNumber
  | strings | nullableStrings | choices | value | nullableValue
  /-- The standalone Arborist bin uses Array without a String alternative. -/
  | array
  deriving Repr, BEq, DecidableEq, Inhabited

def Kind.nullable : Kind → Bool
  | .nullableSwitch | .browser | .nullableText | .nullablePath | .nullableNumber
  | .nullableStrings | .nullableValue => true
  | _ => false

def Kind.multiple : Kind → Bool
  | .strings | .nullableStrings | .choices | .array => true
  | _ => false

def Kind.boolean : Kind → Bool
  | .switch | .nullableSwitch | .color | .browser => true
  | _ => false

/-- npm 12.2.3 workspaces/config/lib/definitions. The differential suite checks the
    key set and consumption categories against the pinned JS definitions. -/
def kinds : List (String × Kind) := groups.flatMap fun (kind, names) =>
    names.map fun name => (name, kind)
where
  groups : List (Kind × List String) := [
    (.switch, ["all", "allow-same-version", "audit", "bin-links", "bypass-2fa", "commit-hooks"]),
    (.switch, ["dangerously-allow-all-scripts", "description", "dev", "diff-ignore-all-space"]),
    (.switch, ["diff-name-only", "diff-no-prefix", "diff-text", "dry-run", "engine-strict", "force"]),
    (.switch, ["foreground-scripts", "format-package-lock", "fund", "git-tag-version", "global", "global-style"]),
    (.switch, ["if-present", "ignore-extension", "ignore-scripts", "include-staged", "include-workspace-root"]),
    (.switch, ["include-attestations", "init-private", "install-links", "json", "legacy-bundling", "legacy-peer-deps"]),
    (.switch, ["link", "long", "offline", "omit-lockfile-registry-resolved", "package-lock", "package-lock-only"]),
    (.switch, ["allow-unused-patches", "ignore-patch-failures", "ignore-existing", "keep-edit-dir", "parseable"]),
    (.switch, ["allow-scripts-pending", "allow-scripts-pin", "prefer-dedupe", "prefer-offline", "prefer-online"]),
    (.switch, ["progress", "provenance", "read-only", "rebuild-bundle", "save", "save-bundle", "save-dev", "save-exact"]),
    (.switch, ["save-optional", "save-peer", "save-prod", "packages-all", "sign-git-commit", "sign-git-tag"]),
    (.switch, ["strict-peer-deps", "strict-allow-scripts", "strict-npmrc", "strict-ssl", "timing", "unicode"]),
    (.switch, ["update-notifier", "usage", "version", "versions", "workspaces-update"]),
    (.nullableSwitch, ["expect-results", "optional", "production", "workspaces", "yes"]),
    (.color, ["color"]), (.browser, ["browser"]),
    (.text, ["call", "diff-dst-prefix", "diff-src-prefix", "editor", "git", "heading", "init-author-email"]),
    (.text, ["init-author-name", "init-license", "init-type", "init.author.email", "init.author.name"]),
    (.text, ["init.license", "message", "pack-destination", "patches-dir", "preid", "save-prefix", "scope"]),
    (.text, ["searchexclude", "searchopts", "shell", "tag", "tag-version-prefix", "user-agent", "viewer"]),
    (.nullableText, ["_auth", "cert", "cpu", "key", "libc", "name", "node-options", "os", "otp", "password", "token-description"]),
    (.nullableText, ["script-shell", "to"]),
    (.path, ["cache", "cafile", "globalconfig", "global-ignore-file", "init-module", "init.module", "node-gyp"]),
    (.path, ["prefix", "provenance-file", "userconfig"]),
    (.nullablePath, ["extension-file", "logs-dir", "edit-dir"]),
    (.number, ["cache-max", "cache-min", "diff-unified", "fetch-retries", "fetch-retry-factor"]),
    (.number, ["fetch-retry-maxtimeout", "fetch-retry-mintimeout", "fetch-timeout", "logs-max", "maxsockets"]),
    (.number, ["searchlimit", "searchstaleness"]),
    (.nullableNumber, ["depth", "expect-result-count", "expires", "min-release-age", "which"]),
    (.strings, ["allow-scripts", "diff", "noproxy", "package", "workspace", "min-release-age-exclude"]),
    (.nullableStrings, ["ca", "cidr", "orgs", "packages", "scopes"]), (.choices, ["include", "omit"]),
    (.value, ["allow-directory", "allow-file", "allow-git", "allow-remote", "auth-type", "init-author-url"]),
    (.value, ["init.author.url", "init-version", "init.version", "install-strategy", "location", "loglevel"]),
    (.value, ["registry", "replace-registry-host", "sbom-format", "sbom-type", "umask"]),
    (.nullableValue, ["access", "also", "audit-level", "before", "https-proxy", "local-address", "lockfile-version"]),
    (.nullableValue, ["only", "proxy", "packages-and-scopes-permission", "orgs-permission"])
  ]

/-- Values are already expanded long flags, optionally followed by an argument. -/
def shorthands : List (String × List String) := [
  ("enjoy-by", ["--before"]), ("d", ["--loglevel", "info"]),
  ("dd", ["--loglevel", "verbose"]), ("ddd", ["--loglevel", "silly"]),
  ("quiet", ["--loglevel", "warn"]), ("q", ["--loglevel", "warn"]),
  ("s", ["--loglevel", "silent"]), ("silent", ["--loglevel", "silent"]),
  ("verbose", ["--loglevel", "verbose"]), ("desc", ["--description"]),
  ("help", ["--usage"]), ("local", ["--no-global"]), ("n", ["--no-yes"]),
  ("no", ["--no-yes"]), ("porcelain", ["--parseable"]), ("readonly", ["--read-only"]),
  ("reg", ["--registry"]), ("iwr", ["--include-workspace-root"]), ("ws", ["--workspaces"]),
  ("a", ["--all"]), ("c", ["--call"]), ("f", ["--force"]), ("g", ["--global"]),
  ("L", ["--location"]), ("l", ["--long"]), ("m", ["--message"]), ("p", ["--parseable"]),
  ("C", ["--prefix"]), ("S", ["--save"]), ("B", ["--save-bundle"]), ("D", ["--save-dev"]),
  ("E", ["--save-exact"]), ("O", ["--save-optional"]), ("P", ["--save-prod"]),
  ("?", ["--usage"]), ("H", ["--usage"]), ("h", ["--usage"]), ("v", ["--version"]),
  ("w", ["--workspace"]), ("y", ["--yes"])
]

local instance : DecidableEq Json := Json.decideEq

/-- Arrays read from ini can contain genuine holes and objects created by
    a dotted section. Neither property can be recovered from JSON alone. -/
inductive ArrayItem where
  | value (slot : Option Json)
  | section (entries : Json.Fields)
  | hole
  | nested (items : List ArrayItem)
  | infinity (negative : Bool)
  deriving Repr

namespace ArrayItem

mutual
def decideEq (a b : ArrayItem) : Decidable (a = b) := by
  cases a <;> cases b <;> try (apply isFalse; intro h; cases h; done)
  · simp only [value.injEq]; infer_instance
  · simp only [«section».injEq]; infer_instance
  · exact .isTrue rfl
  · simp only [nested.injEq]; exact decideItems _ _
  · simp only [infinity.injEq]; infer_instance

def decideItems (a b : List ArrayItem) : Decidable (a = b) := by
  cases a <;> cases b <;> try (apply isFalse; intro h; cases h; done)
  · exact .isTrue rfl
  · rename_i x xs y ys
    simp only [List.cons.injEq]
    letI := decideEq x y
    letI := decideItems xs ys
    infer_instance
end

instance : DecidableEq ArrayItem := decideEq

def slot (item : ArrayItem) : Option Json :=
  match item with
  | .value v => v
  | .section xs => some (.obj xs)
  | .hole => none
  | .infinity _ => some .null
  | .nested xs => some (.arr (xs.map fun i => i.slot.getD .null))
termination_by sizeOf item
decreasing_by decreasing_tactic

/-- String conversion and environment export use the signed spelling.
    JSON output still projects non-finite numbers to null via slot. -/
def stringItem (item : ArrayItem) : Json :=
  match item with
  | .infinity neg => .str (if neg then "-Infinity" else "Infinity")
  | .nested xs => .arr (xs.map fun v => v.stringItem)
  | other => other.slot.getD .null
termination_by sizeOf item
decreasing_by decreasing_tactic

def hasSection (item : ArrayItem) : Bool :=
  match item with
  | .section _ => true
  | .nested xs => xs.attach.any (fun v => v.val.hasSection)
  | _ => false
termination_by sizeOf item
decreasing_by
  have lt := List.sizeOf_lt_of_mem v.property
  simp_wf
  omega

end ArrayItem

inductive Value where
  | text (s : String)
  | flag (b : Bool)
  | number (n : Decimal)
  | emptyList
  | sequence (items : List (Option Json))
  | indexed (items : List ArrayItem)
  | undefined
  | record (isSection : Bool) (entries : Json.Fields)
  | infinity | negativeInfinity
  /-- A Date that nopt rejects. A finite instant with a negative local
      year keeps its ISO spelling. An invalid instant serializes as null. -/
  | invalidDate (iso : Option String)
  | null
  deriving Repr, DecidableEq, Inhabited

/-- An explicit undefined hides lower sources. In an array it has a
    position but JSON.stringify writes null there. -/
def Value.array (xs : List Json) : Value := .sequence (xs.map some)

def Value.jsonItems (xs : List (Option Json)) : List Json :=
  xs.map (·.getD .null)

def Value.render : Value → String
  | .text s => s
  | .flag b => toString b
  | .number n => toString n
  | .emptyList => ""
  | .sequence xs => Inspect.asString (.arr (jsonItems xs))
  | .indexed xs => Inspect.asString (.arr (xs.map ArrayItem.stringItem))
  | .undefined => "undefined"
  | .record _ _ => "[object Object]"
  | .infinity => "Infinity"
  | .negativeInfinity => "-Infinity"
  | .invalidDate iso => iso.getD "Invalid Date"
  | .null => "null"

def Value.ofJson : Json → Value
  | .str s => .text s
  | .num n => .number n
  | .bool b => .flag b
  | .null => .null
  | .arr xs => .array xs
  | .obj xs => .record false xs

def Value.json : Value → Json
  | .null | .undefined | .infinity | .negativeInfinity => .null
  | .invalidDate iso => (iso.map Json.str).getD .null
  | .number n => .num n
  | .flag b => .bool b
  | .text s => .str s
  | .emptyList => .arr []
  | .sequence xs => .arr (jsonItems xs)
  | .indexed xs => .arr (jsonItems (xs.map ArrayItem.slot))
  | .record _ xs => .obj xs

def Value.slot (v : Value) : Option Json :=
  if v == .undefined then none else some v.json

def Value.ofSlot : Option Json → Value
  | none => .undefined
  | some item => ofJson item

def Value.ofItem : ArrayItem → Value
  | .value slot => ofSlot slot
  | .section xs => .record true xs
  | .hole => .undefined
  | .nested xs => .indexed xs
  | .infinity neg => if neg then .negativeInfinity else .infinity

def Value.toItem : Value → ArrayItem
  | .record true xs => .section xs
  | .indexed xs => .nested xs
  | .infinity => .infinity false
  | .negativeInfinity => .infinity true
  | v => .value v.slot

def Value.needsIndex : Value → Bool
  | .record true _ | .indexed _ | .infinity | .negativeInfinity => true
  | _ => false

/-- Projecting a list through a dependency option must preserve section
    identity even when items are inherited from a different source. -/
def Value.fromValues (values : List Value) : Value :=
  if values.any needsIndex then .indexed (values.map toItem)
  else .sequence (values.map slot)

def Value.slots? : Value → Option (List (Option Json))
  | .sequence xs => some xs
  | .indexed xs => some (xs.map ArrayItem.slot)
  | _ => none

def Value.values : Value → List Value
  | .emptyList => []
  | .sequence xs => xs.map ofSlot
  | .indexed xs => xs.map ofItem
  | v => [v]

def Value.truthy : Value → Bool
  | .null | .undefined => false
  | .flag b => b
  | .text s => !s.isEmpty
  | .number n => n.mantissa != 0
  | _ => true

/-- Array iteration during nopt validation skips holes. The raw array
    still keeps their positions when displayed or written. -/
def Value.presentItems (xs : List ArrayItem) : List Value :=
  xs.filterMap fun item => match item with
  | .hole => none
  | other => some (ofItem other)

def Value.present : Value → List Value
  | .indexed xs => presentItems xs
  | v => v.values

/-- Array.join converts its members recursively. Stringifying an ordinary
    object, however, does not visit the object's data properties. -/
def badStringInput (value : Json) : Bool :=
  match value with
  | .obj fields => (fields.lookup "toString").isSome
  | .arr xs => xs.attach.any (fun x => badStringInput x.val)
  | _ => false
termination_by sizeOf value
decreasing_by
  have lt := List.sizeOf_lt_of_mem x.property
  simp_wf
  omega

def badStringSlot (slot : Option Json) : Bool := slot.any badStringInput

def Value.noPrimitive : Value → Bool
  | .record isSection xs => isSection || (xs.lookup "toString").isSome
  | .sequence xs => xs.any badStringSlot
  | .indexed xs => xs.any fun item => item.hasSection || badStringSlot item.slot
  | _ => false

/-- Bindings are stored newest first, keeping repeated flags for list options. -/
abbrev Bindings := List (String × Value)

end Vnpm.Config
