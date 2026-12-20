namespace Vnpm.CLI

structure OptionDoc where
  ref : String
  key : String
  usage : String
  description : String
  short : String
  aliases : List String
  exclusive : List String
  required : Bool
  boolean : Bool

structure CommandDoc where
  parent : String
  name : String
  description : String
  forms : List String
  options : Option (List String)
  children : List String
  workspaces : Bool
  ignoreImplicitWorkspace : Bool
  ownDefinitions : Bool
  skipConfigValidation : Bool

def CommandDoc.path (doc : CommandDoc) : String :=
  if doc.parent.isEmpty then doc.name else doc.parent ++ " " ++ doc.name

end Vnpm.CLI
