# Intent: Make a new QOS Main disk holding the distribution's apps.
# Owns: reading distribution.toml, fetching and building each pinned app with
#   the named SDK, checking what was built, and writing the disk.
# Neighbors: distribution.toml; the SDK's `qos build` and `qos disk`.
#
#   fpr sol disk.sol NEW.disk [--size MIB] [--manifest FILE]
#   fpr sol disk.sol status [--manifest FILE]
#
# The SDK ships no apps, so a fresh Main disk is empty: this gives it the
# distribution's. Each app is cloned (into ~/.cache/qos-distribution/src/ID,
# reused next time), checked out at its pinned commit, and built with
# `qos build` from the SDK the manifest names (~/.qos/VERSION; QOSMETA_HOME
# overrides ~/.qos). What `qos disk add` reports must be the pinned id and
# version, so a pin that names the wrong commit is caught. Every app is built
# before the disk is made, and the disk is written under a temporary name and
# renamed at the end: a failure leaves no disk behind. NEW.disk must not exist.
#
# `status` compares each pin with its repository's main and changes nothing.
C = use "sol/lib/cli".
P = use "sol/lib/proc".
D = use "sol/lib/digest".
Toml = use "std/toml".
J = use "std/json".
O = use "std/option".

usage = "usage: fpr sol disk.sol NEW.disk [--size MIB] [--manifest FILE]\n       fpr sol disk.sol status [--manifest FILE]".

# ---- running programs -----------------------------------------------------------
query argv = case Proc.query (P.spec argv) of
    Ok r -> (case P.output (Ok r) of Ok out -> Str.trim out | Err why -> error "{Str.join " " argv}: {why}")
  | Err why -> error "{Str.join " " argv}: {why}".
command argv = commandIn "" argv.
commandIn dir argv = case Proc.streamNow (P.inDir dir (P.spec argv)) of
    Ok 0 -> Unit
  | Ok code -> error "{Str.join " " argv}: exit {code}"
  | Err why -> error "{Str.join " " argv}: {why}".

# a path's presence, asked of `test`: a Sol `exists` would make the statement's
# transaction lock beside the path, and the SDK's directory is read-only
present path = P.succeeded (Proc.query (P.spec ["test", "-e", path])).
envOr name fallback = case Env.get name of Ok (EnvText v) -> (if v == "" then fallback else v) | _ -> fallback.
home = envOr "HOME" "".
cacheDir = "{home}/.cache/qos-distribution".

# ---- the manifest ---------------------------------------------------------------
field what key v = case J.field key v of
    O.Some (J.Text s) -> s
  | _ -> error "{what}: `{key}` must be a string".
isHex c = (c >= 48 and c <= 57) or (c >= 97 and c <= 102).
appOf v =
  id = field "an [[app]]" "id" v;
  what = "app {id}";
  rev = field what "rev" v;
  _ = if Str.len rev == 40 and List.all isHex (Str.codes rev) then Unit else error "{what}: `rev` must be a full commit (40 lowercase hex digits)";
  { id = id, version = field what "version" v, git = field what "git" v, rev = rev }.
readManifest path =
  doc = case Toml.parse (readPath path) of Ok v -> v | Err why -> error "{path}: {why}";
  dist = case J.field "distribution" doc of O.Some d -> d | O.None -> error "{path}: no [distribution] table";
  apps = case J.field "app" doc of O.Some (J.Sequence xs) -> List.map appOf xs | _ -> error "{path}: no [[app]] entries";
  ids = List.map (fn a -> a.id) apps;
  _ = List.map (fn i -> if List.len (List.filter (fn j -> j == i) ids) > 1 then error "{path}: app {i} is listed twice" else Unit) ids;
  { name = field path "name" dist, version = field path "version" dist, sdk = field path "sdk" dist, apps = apps }.

# ---- the SDK ----------------------------------------------------------------------
sdkQos sdk =
  qos = "{envOr "QOSMETA_HOME" "{home}/.qos"}/{sdk}/bin/qos";
  _ = if present qos then Unit else error "SDK {sdk} is not installed: qosmeta install {sdk} (or qosmeta install --archive FILE --sha256 HEX)";
  said = query [qos, "--version"];
  if Str.startsWith "QOS Portable {sdk} " said then qos else error "{qos} says \"{said}\", not SDK {sdk}".

# ---- the apps ---------------------------------------------------------------------
# the app's checkout, at its pinned commit
fetchApp app =
  dir = "{cacheDir}/src/{app.id}";
  _ = if present "{dir}/.git"
      then (_ = command ["git", "-C", dir, "remote", "set-url", "origin", app.git]; command ["git", "-C", dir, "fetch", "--quiet", "origin"])
      else (_ = command ["mkdir", "-p", "{cacheDir}/src"]; command ["git", "clone", "--quiet", app.git, dir]);
  _ = command ["git", "-C", dir, "-c", "advice.detachedHead=false", "checkout", "--quiet", "--detach", app.rev];
  got = query ["git", "-C", dir, "rev-parse", "HEAD"];
  if got == app.rev then dir else error "app {app.id}: checked out {got}, not {app.rev}".
buildApp qos app =
  _ = print "disk: {app.id} {app.version} at {Str.slice app.rev 0 12}";
  dir = fetchApp app;
  _ = command ["rm", "-rf", "{dir}/build"];
  _ = commandIn dir [qos, "build"];
  qa = "{dir}/build/{app.id}.qa";
  if present qa then (app, qa) else error "app {app.id}: qos build made no build/{app.id}.qa (is its qos.toml id \"{app.id}\"?)".
addApp qos disk built =
  (app, qa) = built;
  said = (case Proc.query (P.spec [qos, "disk", "add", disk, qa]) of r -> case P.output r of Ok out -> Ok (Str.trim out) | Err why -> Err "app {app.id}: qos disk add: {why}");
  case said of
      Ok line -> if Str.indexOf "({app.id} {app.version})" line >= 0 then Ok Unit
        else Err "app {app.id}: the disk was given \"{line}\"; the manifest pins {app.id} {app.version}"
    | Err why -> Err why.
addAll : _ -> _ -> (builts : List _ | measure builts) -> Result Unit String.
addAll qos disk builts = case builts of
    [] -> Ok Unit
  | b :: rest -> (case addApp qos disk b of Ok u -> addAll qos disk rest | Err why -> Err why).

makeDisk manifestPath out size =
  _ = if present out then error "{out} exists; disk.sol makes a new disk" else Unit;
  m = readManifest manifestPath;
  qos = sdkQos m.sdk;
  built = List.map (buildApp qos) m.apps;
  partial = "{out}.partial";
  _ = command ["rm", "-f", partial];
  _ = command ([qos, "disk", "create", partial] + (if size == "" then [] else ["--size", size]));
  _ = case addAll qos partial built of Ok u -> Unit | Err why -> (_ = command ["rm", "-f", partial]; error why);
  _ = command ["mv", partial, out];
  _ = print "disk: {out}: {m.name} {m.version}, SDK {m.sdk}, {List.len built} apps";
  List.map (fn b -> (app, qa) = b; print "  /apps/{app.id}.qa  {app.id} {app.version}  {Str.slice app.rev 0 12}  sha256 {unwrap (D.sha256File qa)}") built.

status manifestPath =
  m = readManifest manifestPath;
  _ = print "{m.name} {m.version}, SDK {m.sdk}";
  List.map (fn app ->
    head = (case Str.words (query ["git", "ls-remote", app.git, "refs/heads/main"]) of h :: _ -> h | _ -> "");
    note = (if head == app.rev then "main" else if head == "" then "no main branch" else "main is {Str.slice head 0 12}");
    print "  {app.id} {app.version}  {Str.slice app.rev 0 12}  ({note})") m.apps.

>! opts = unwrap (C.parse [C.Option "size" "" C.One, C.Option "manifest" "" C.One] (args Unit));
  manifest = C.valueOr "distribution.toml" "manifest" opts;
  case C.operands opts of
      ["status"] -> (_ = status manifest; Unit)
    | [out] -> (_ = makeDisk manifest out (C.valueOr "" "size" opts); Unit)
    | _ -> error usage.
