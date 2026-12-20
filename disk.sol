# Intent: Make a new QOS Main disk holding the distribution's apps.
# Owns: reading distribution.toml, getting each pinned app's .qa (its release,
#   or a build from source), checking it, and writing the disk.
# Neighbors: distribution.toml; GitHub releases; the SDK's `qos build` and `qos disk`.
#
#   fpr sol disk.sol NEW.disk [--size MIB] [--manifest FILE] [--from-source]
#   fpr sol disk.sol status [--manifest FILE]
#
# The SDK ships no apps, so a fresh Main disk is empty: this gives it the
# distribution's. Each app's `{id}.qa` is downloaded from its repository's
# release `v{version}` into ~/.cache/qos-distribution/qa (kept and reused while
# its sha256 still matches), and must have the manifest's sha256.
# With --from-source each app is instead cloned (into
# ~/.cache/qos-distribution/src/ID), checked out at its pinned `rev` and built
# with `qos build` of the SDK it was released with (the app's `sdk`, else the
# distribution's); the build must have the same sha256, so this also checks
# that a release is what its source makes.
#
# The SDK is the one the manifest names (~/.qos/VERSION; QOSMETA_HOME overrides
# ~/.qos). What `qos disk add` reports must be the pinned id and version. Every
# app is got and checked before the disk is made, and the disk is written under
# a temporary name and renamed at the end: a failure leaves no disk behind.
# NEW.disk must not exist.
#
# `status` compares each pin with its repository's main and its release tag,
# and changes nothing.
C = use "sol/lib/cli".
P = use "sol/lib/proc".
D = use "sol/lib/digest".
# std/string works with both the 0.23 and current Sol preludes.
S = use "std/string".
Toml = use "std/toml".
J = use "std/json".
O = use "std/option".

usage = "usage: fpr sol disk.sol NEW.disk [--size MIB] [--manifest FILE] [--from-source]\n       fpr sol disk.sol status [--manifest FILE]".

# ---- running programs -----------------------------------------------------------
query argv = case Proc.query (P.spec argv) of
    Ok r -> (case P.output (Ok r) of Ok out -> S.trim out | Err why -> error "{S.join " " argv}: {why}")
  | Err why -> error "{S.join " " argv}: {why}".
command argv = commandIn "" argv.
commandIn dir argv = case Proc.streamNow (P.inDir dir (P.spec argv)) of
    Ok 0 -> Unit
  | Ok code -> error "{S.join " " argv}: exit {code}"
  | Err why -> error "{S.join " " argv}: {why}".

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
hexOf what key n v =
  s = field what key v;
  if S.length s == n and List.all isHex (S.codes s) then s else error "{what}: `{key}` must be {n} lowercase hex digits".
appOf sdk v =
  id = field "an [[app]]" "id" v;
  what = "app {id}";
  git = field what "git" v;
  version = field what "version" v;
  _ = if S.startsWith "https://github.com/" git and S.endsWith ".git" git then Unit else error "{what}: `git` must be https://github.com/OWNER/REPO.git";
  base = S.dropRight 4 git;
  { id = id, version = version, git = git, rev = hexOf what "rev" 40 v, sha256 = hexOf what "sha256" 64 v,
    tag = "v{version}", url = "{base}/releases/download/v{version}/{id}.qa",
    sdk = (case J.field "sdk" v of O.Some (J.Text s) -> s | O.None -> sdk | other -> error "{what}: `sdk` must be a string") }.
readManifest path =
  doc = case Toml.parse (readPath path) of Ok v -> v | Err why -> error "{path}: {why}";
  dist = case J.field "distribution" doc of O.Some d -> d | O.None -> error "{path}: no [distribution] table";
  sdk = field path "sdk" dist;
  apps = case J.field "app" doc of O.Some (J.Sequence xs) -> List.map (appOf sdk) xs | _ -> error "{path}: no [[app]] entries";
  ids = List.map (fn a -> a.id) apps;
  _ = List.map (fn i -> if List.len (List.filter (fn j -> j == i) ids) > 1 then error "{path}: app {i} is listed twice" else Unit) ids;
  { name = field path "name" dist, version = field path "version" dist, sdk = sdk, apps = apps }.

# ---- the SDK ----------------------------------------------------------------------
sdkQos sdk =
  qos = "{envOr "QOSMETA_HOME" "{home}/.qos"}/{sdk}/bin/qos";
  _ = if present qos then Unit else error "SDK {sdk} is not installed: qosmeta install {sdk} (or qosmeta install --archive FILE --sha256 HEX)";
  said = query [qos, "--version"];
  if S.startsWith "QOS Portable {sdk} " said then qos else error "{qos} says \"{said}\", not SDK {sdk}".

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
sha path = unwrap (D.sha256File path).
checked app qa how =
  got = sha qa;
  if got == app.sha256 then (app, qa) else error "app {app.id}: {how} has sha256 {got}; the manifest pins {app.sha256}".
buildApp app =
  qos = sdkQos app.sdk;
  _ = print "disk: {app.id} {app.version}: building {S.left 12 app.rev} with SDK {app.sdk}";
  dir = fetchApp app;
  _ = command ["rm", "-rf", "{dir}/build"];
  _ = commandIn dir [qos, "build"];
  qa = "{dir}/build/{app.id}.qa";
  _ = if present qa then Unit else error "app {app.id}: qos build made no build/{app.id}.qa (is its qos.toml id \"{app.id}\"?)";
  checked app qa "the build of {S.left 12 app.rev}".
# the release's .qa, downloaded once and kept while it still has its sha256
releaseApp app =
  dir = "{cacheDir}/qa";
  qa = "{dir}/{app.id}-{app.version}.qa";
  _ = if present qa and sha qa == app.sha256 then print "disk: {app.id} {app.version}: release (cached)"
      else (_ = print "disk: {app.id} {app.version}: downloading {app.url}";
            _ = command ["mkdir", "-p", dir];
            _ = command ["curl", "--fail", "--silent", "--show-error", "--location", "--output", "{qa}.part", app.url];
            got = sha "{qa}.part";
            if got == app.sha256 then command ["mv", "{qa}.part", qa]
            else (_ = command ["rm", "-f", "{qa}.part"]; error "app {app.id}: {app.url} has sha256 {got}; the manifest pins {app.sha256}"));
  checked app qa "the release file".
appUrl id = "/apps/{id}.qa".
addApp qos disk built =
  (app, qa) = built;
  url = appUrl app.id;
  said = (case Proc.query (P.spec [qos, "disk", "add", disk, qa, url]) of r -> case P.output r of Ok out -> Ok (S.trim out) | Err why -> Err "app {app.id}: qos disk add: {why}");
  case said of
      Ok line -> if S.startsWith "Added {url} ({app.id} {app.version}) " line then Ok Unit
        else Err "app {app.id}: the disk was given \"{line}\"; the manifest pins {app.id} {app.version}"
    | Err why -> Err why.
addAll : _ -> _ -> (builts : List _ | measure builts) -> Result Unit String.
addAll qos disk builts = case builts of
    [] -> Ok Unit
  | b :: rest -> (case addApp qos disk b of Ok u -> addAll qos disk rest | Err why -> Err why).

makeDisk manifestPath out size fromSource =
  _ = if present out then error "{out} exists; disk.sol makes a new disk" else Unit;
  m = readManifest manifestPath;
  qos = sdkQos m.sdk;
  built = List.map (if fromSource then buildApp else releaseApp) m.apps;
  partial = "{out}.partial";
  _ = command ["rm", "-f", partial];
  _ = command ([qos, "disk", "create", partial] + (if size == "" then [] else ["--size", size]));
  _ = case addAll qos partial built of Ok u -> Unit | Err why -> (_ = command ["rm", "-f", partial]; error why);
  _ = command ["mv", partial, out];
  _ = print "disk: {out}: {m.name} {m.version}, SDK {m.sdk}, {List.len built} apps";
  List.map (fn b -> (app, qa) = b; print "  {appUrl app.id}  {app.id} {app.version}  {S.left 12 app.rev}  sha256 {app.sha256}") built.

status manifestPath =
  m = readManifest manifestPath;
  _ = print "{m.name} {m.version}, SDK {m.sdk}";
  List.map (fn app ->
    head = firstWord (query ["git", "ls-remote", app.git, "refs/heads/main"]);
    tagged = firstWord (query ["git", "ls-remote", app.git, "refs/tags/{app.tag}"]);
    note = (if head == app.rev then "main" else if head == "" then "no main branch" else "main is {S.left 12 head}");
    tagNote = (if tagged == app.rev then "{app.tag} here" else if tagged == "" then "NO TAG {app.tag}" else "{app.tag} IS {S.left 12 tagged}");
    print "  {app.id} {app.version}  {S.left 12 app.rev}  ({note}; {tagNote})") m.apps.
firstWord s = case S.words s of h :: _ -> h | _ -> "".

>! opts = unwrap (C.parse [C.Option "size" "" C.One, C.Option "manifest" "" C.One, C.Option "from-source" "" C.Switch] (args Unit));
  manifest = C.valueOr "distribution.toml" "manifest" opts;
  case C.operands opts of
      ["status"] -> (_ = status manifest; Unit)
    | [out] -> (_ = makeDisk manifest out (C.valueOr "" "size" opts) (C.flag "from-source" opts); Unit)
    | _ -> error usage.
