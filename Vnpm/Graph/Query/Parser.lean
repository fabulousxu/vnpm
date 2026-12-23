import Vnpm.Graph.Tree

namespace Vnpm.Graph.Query

def trim (s : String) := s.trimAscii.toString

def unescape (s : String) : String := Id.run do
  let mut result := ""
  let mut escaped := false
  for c in s.toList do
    if !escaped && c == '\\' then escaped := true
    else
      result := result.push c
      escaped := false
  return result

def unquote (s : String) : String :=
  if (s.startsWith "\"" && s.endsWith "\"") || (s.startsWith "'" && s.endsWith "'") then
    ((s.drop 1).dropEnd 1).toString
  else s

def pushPart (out : Array String) (s : String) :=
  if s.isEmpty then out else out.push s

/-- Split only at unquoted, top-level boundaries. Argument mode leaves
    selector syntax intact until its enclosing pseudo-class has been read. -/
def pieces (s : String) (arguments := false) : Except Error (List String) := do
  let mut out := #[]
  let mut part := ""
  let mut closes : List Char := []
  let mut quote := none
  let mut escaped := false
  for c in s.toList do
    if escaped then
      part := part.push c
      escaped := false
    else if c == '\\' then
      part := part.push c
      escaped := true
    else if quote.isSome then
      if quote == some c then quote := none
      part := part.push c
    else if c == '\'' || c == '"' then
      quote := some c
      part := part.push c
    else if c == '(' || c == '[' then
      if !arguments && closes.isEmpty && c == '[' then
        out := pushPart out part
        part := ""
      closes := (if c == '(' then ')' else ']') :: closes
      part := part.push c
    else if c == ')' || c == ']' then
      if closes.head? != some c then throw ⟨"", "Expected an opening " ++
        (if c == ')' then "parenthesis." else "square bracket.")⟩
      closes := closes.tail
      part := part.push c
    else if !closes.isEmpty then part := part.push c
    else if c == ',' then
      out := if arguments then out.push (trim part) else (pushPart out part).push ","
      part := ""
    else if !arguments && (c.isWhitespace || ['>', '~', '+', '*'].contains c) then
      out := (pushPart out part).push (if c.isWhitespace then " " else String.singleton c)
      part := ""
    else if !arguments && ['.', '#', ':'].contains c then
      out := pushPart out part
      part := String.singleton c
    else part := part.push c
  if quote.isSome then throw ⟨"", "Unclosed quote"⟩
  if closes.contains ']' then throw ⟨"", "Expected a closing square bracket."⟩
  if !closes.isEmpty then throw ⟨"", "Cannot read properties of undefined (reading '1')"⟩
  return (if arguments then out.push (trim part) else pushPart out part).toList

structure Matcher where
  property : String
  op : String := ""
  value : String := ""
  insensitive : Bool := false
  path : List (Option String) := []
  deriving Repr, BEq, Inhabited

def attr (raw : String) : Except Error Matcher := do
  if !raw.startsWith "[" || !raw.endsWith "]" then
    throw ⟨"EQUERYATTR", "`:attr` pseudo-class expects an attribute matcher as the last value"⟩
  let body := trim ((raw.drop 1).dropEnd 1).toString
  let k := body.takeWhile (· != '=')
  let key := trim k.toString
  if k.toString.length == body.length then return {property := unescape key}
  if key.endsWith "!" then throw ⟨"", "Unexpected \"!\" found."⟩
  let multi := ["~", "*", "|", "^", "$"].find? (key.endsWith ·)
  let op := multi.getD "" ++ "="
  let property := unescape (trim (key.dropEnd (op.length - 1)).toString)
  let v := trim (body.drop (k.toString.length + 1)).toString
  let insensitive := v.endsWith " i" || v.endsWith " I"
  let v := if insensitive then trim (v.dropEnd 2).toString else v
  return {property, op, value := unescape (unquote v), insensitive}

def inner (s : String) : String :=
  (((s.dropWhile (· != '(')).drop 1).dropEnd 1).toString

def nestedAttr (raw : String) : Nat → Except Error Matcher
  | 0 => .error ⟨"", "attribute selector depth exceeded"⟩
  | fuel + 1 => do
    let args ← pieces raw true
    let last := args.getLast?.getD ""
    if last.isEmpty then throw ⟨"", "Cannot read properties of undefined (reading 'type')"⟩
    let path := args.dropLast.map (fun x => some (unescape x))
    if last.startsWith ":attr(" then
      let child ← nestedAttr (inner last) fuel
      return { child with path := path ++ [none] ++ child.path }
    return { (← attr last) with path }

structure VersionTest where
  expression : String
  matcher : Matcher := {property := "version"}
  op : String := "infer"
  deriving Repr, BEq, Inhabited

def versionTest (raw : String) : Except Error VersionTest := do
  let args ← pieces raw true
  if args.length == 1 then return {expression := raw}
  let mut op := "infer"
  if let [_, _, last] := args then
    if last.startsWith "[" || last.startsWith ":" || last.startsWith "." then
      throw ⟨"ESEMVERFUNC", "`:semver` pseudo-class expects a function name as last value"⟩
    op := unquote last
  let a := args.headD ""
  let b := args[1]?.getD ""
  let literal := fun (s : String) =>
    !["[", ":", ".", "#", "*", "'", "\""].any (s.startsWith ·)
  let (expr, path) ← if literal a then pure (a, b) else if literal b then pure (b, a)
    else throw ⟨"ESEMVERVALUE", "`:semver` pseudo-class expects a static value in the first or second position"⟩
  return {expression := expr, op, matcher := ← nestedAttr path (path.length + 1)}

structure Condition where
  severities : List String := []
  cwes : List String := []
  deriving Repr, BEq, Inhabited

def condition (raw : String) : Except Error Condition := do
  let mut result : Condition := {}
  for token in ← pieces raw do
    unless token.startsWith "[" && token.endsWith "]" do
      throw ⟨"EQUERYATTR",":vuln pseudo-class only accepts attribute matchers or \"cwe\" tag"⟩
    let m ← attr token
    unless ["severity","cwe"].contains m.property do
      throw ⟨"EQUERYATTR",":vuln pseudo-class only matches \"severity\" and \"cwe\" attributes"⟩
    unless m.op.isEmpty || m.op == "=" do
      throw ⟨"EQUERYATTR",":vuln pseudo-class attribute selector only accepts \"=\" operator"⟩
    let value := if m.op.isEmpty then "*" else m.value
    if m.property == "severity" then result := {result with severities := value :: result.severities}
    else result := {result with cwes := value :: result.cwes}
  return result

inductive Selector where
  | all
  | id (name : String)
  | dep (kind : String)
  | attribute (matcher : Matcher)
  | version (test : VersionTest)
  | vuln (conditions : List Condition)
  | pseudo (name argument : String)
  | nested (name : String) (groups : List (List (String × Selector)))
  deriving Repr, Inhabited

abbrev Groups := List (List (String × Selector))

def unsupported (kind : String) : Error :=
  ⟨"EQUERYNOSELECTOR", "`" ++ kind ++ "` is not a supported selector."⟩

def atom (token : String) (nested : String → Except Error Groups) : Except Error Selector := do
  if token == "*" then return .all
  if token.startsWith "." then return .dep (unescape (token.drop 1).toString)
  if token.startsWith "#" then return .id (unescape (token.drop 1).toString)
  if token.startsWith "[" then return .attribute (← attr token)
  if token.startsWith "'" || token.startsWith "\"" then throw (unsupported "string")
  if !token.startsWith ":" then throw (unsupported "tag")
  let name := ((token.drop 1).takeWhile (· != '(')).toString
  let value := inner token
  match name with
  | "attr" => return .attribute (← nestedAttr value (token.length + 1))
  | "semver" => return .version (← versionTest value)
  | "has" | "not" | "is" =>
    -- An explicit empty pair of parentheses creates one empty selector.
    -- Without parentheses these pseudo-classes have no selectors at all.
    if token.contains '(' && value.isEmpty then return .nested name [[]]
    return .nested name (← nested value)
  | "vuln" => return .vuln (← (← pieces value true).mapM condition)
  | "outdated" =>
    if !token.contains '(' then return .pseudo name "any"
    return .pseudo name ((← pieces value true).headD "")
  | "type" =>
    if !token.contains '(' then throw ⟨"", "Cannot read properties of undefined (reading 'nodes')"⟩
    return .pseudo name ((← pieces value true).headD "")
  | "path" =>
    if !token.contains '(' then return .pseudo name "undefined"
    return .pseudo name ((← pieces value true).headD "")
  | _ => return .pseudo name value

def parseAt (query : String) : Nat → Except Error Groups
  | 0 => .error ⟨"", "selector depth exceeded"⟩
  | fuel + 1 => do
    if query.isEmpty then return []
    if query.contains "\\/" then throw ⟨"", "Unexpected '/'. Escaping special characters with \\ may help."⟩
    let mut groups := #[]
    let mut group := #[]
    let mut relation := ""
    for token in ← pieces query do
      if token == "," then
        groups := groups.push group.toList
        group := #[]
        relation := ""
      else if token == " " then
        if !group.isEmpty && relation.isEmpty then relation := " "
      else if [">", "~", "+"].contains token then relation := token
      else
        let item ← atom token (parseAt · fuel)
        group := group.push (relation, item)
        relation := ""
    return (groups.push group.toList).toList

def parse (query : String) : Except Error Groups := parseAt query (query.length + 1)

end Vnpm.Graph.Query
