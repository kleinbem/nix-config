# Shared invocable-persona definitions for mac-mini (persona-runtime + secrets).
# A persona is invocable when its `tool` is wired into persona-runtime's toolSpecs.
{ lib }:
let
  personas = import ../personas.nix;
  toolApiKeyField = {
    gemini-cli = "gemini_api_key";
    claude-code = "anthropic_api_key";
  };
  invocablePersonas = lib.filterAttrs (_: p: toolApiKeyField ? ${p.tool}) personas;
in
{
  inherit toolApiKeyField invocablePersonas;
  invocablePersonaNames = lib.attrNames invocablePersonas;
}
