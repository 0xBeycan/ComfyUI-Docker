#!/usr/bin/env python3
"""Move the RunPod and vast.ai templates in templates/templates.json to a released version's image tags.

Usage, from anywhere in the repo: python3 .github/templates.py X.Y.Z [--apply] [--forward-only]
Without --apply it only prints what it would change. The api and ui tags, and the ComfyUI, Python, torch and
CUDA versions, come from docker-bake.hcl at the release tag vX.Y.Z, and the tags must be on Docker Hub before any
template is touched. templates.json and the READMEs it names come from the same tag (from the checked-out tree
for a tag that predates templates/). Their placeholders ({comfyui}, {python}, {torch}, {cuda}) take the
release's versions; a version written out instead, or an unknown placeholder, stops the run before any template
is read. Every template is read before any is changed. A template keeps every field it has except its name, its
image tag, its README when the data file names a readme, and on RunPod its port labels when the data file names
port_labels (a label for a port the template does not expose stops the run). A template already there is left
alone; with --forward-only (a release's run) so is one on a newer version than the release. vast.ai finds a
template by its
name on any version and makes every edit a new template with a new id: the old one is deleted once the new one
reads back with its name on the tag, so each name has one template. A name a failed run left with two, one made
from the other, loses the older (once the newer reads back) before the newer moves. The keys come from
RUNPOD_API_KEY and VAST_API_KEY, go only into request headers and never follow a redirect; an error prints only
its HTTP status, never a response. templates.yml runs this after each release.
"""

import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HUB = "https://hub.docker.com/v2/namespaces/{}/repositories/{}/tags/{}"
RUNPOD = "https://api.runpod.io/graphql"
VAST = "https://console.vast.ai"
RUNPOD_READ = ("query { myself { podTemplates { id name imageName readme containerDiskInGb volumeInGb "
               "volumeMountPath ports isPublic isServerless startJupyter startSsh startScript advancedStart "
               "containerRegistryAuthId dockerArgs env { key value } category portsConfig { port name } } } }")
RUNPOD_SAVE = "mutation($input: SaveTemplateInput) { saveTemplate(input: $input) { id } }"
# saveTemplate replaces the whole template, so its input is every field read back (runpodctl's port-label write
# sends the same set) and a save changes only name, imageName, readme and the port labels (portsConfig).
RUNPOD_FIELDS = ("id", "name", "imageName", "readme", "containerDiskInGb", "volumeInGb", "volumeMountPath",
                 "ports", "isPublic", "isServerless", "startJupyter", "startSsh", "startScript", "advancedStart",
                 "containerRegistryAuthId", "dockerArgs", "category", "portsConfig")
# Every field vast.ai's edit takes besides id, hash_id, extra_filters and readme: an edit keeps only what it is sent.
VAST_FIELDS = ("name", "image", "tag", "env", "onstart", "runtype", "ssh_direct", "use_ssh", "jup_direct",
               "jupyter_dir", "use_jupyter_lab", "docker_login_repo", "docker_login_user", "docker_login_pass",
               "recommended_disk_space", "desc", "args_str", "href", "repo", "private", "volume_info",
               "readme_visible")
# A placeholder in a name or README, filled with the release's version of it.
PLACEHOLDER = re.compile(r"\{(\w+)\}")
# A version written out instead of a placeholder: any X.Y in a name, and a ComfyUI, Python, torch or CUDA version
# in a README (.github/doc-tags.sh checks the READMEs the same way before a release).
NAME_VERSION = re.compile(r"\d+\.\d+")
README_VERSION = re.compile(r"(?:ComfyUI v?|Python |torch |CUDA )\d+(?:\.\d+)+")


class Fail(Exception):
    pass


ERRORS = (Fail, OSError, ValueError, KeyError, TypeError)


class NoRedirect(urllib.request.HTTPRedirectHandler):
    """A redirect fails the request, so a key in its headers never goes to another URL."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        url = urllib.parse.urlsplit(req.full_url)
        raise Fail(f"{req.get_method()} {url.netloc}{url.path}: HTTP {code}, a redirect: not followed")


OPEN = urllib.request.build_opener(NoRedirect).open


def http(method, url, key=None, body=None):
    """(status, JSON body or None) of one request; a 429 waits for the server's Retry-After and is sent again.
    A response is never printed: it may echo the request, and a template's env with it."""
    headers = {"User-Agent": "comfyui-docker-templates", "Accept": "application/json"}
    if key:
        headers["Authorization"] = f"Bearer {key}"
    data = None
    if body is not None:
        data = json.dumps(body).encode()
        headers["Content-Type"] = "application/json"
    for attempt in range(6):
        request = urllib.request.Request(url, data=data, headers=headers, method=method)
        try:
            with OPEN(request, timeout=60) as response:
                status, raw = response.status, response.read()
        except urllib.error.HTTPError as error:
            status, raw = error.code, error.read()
            if status == 429 and attempt < 5:
                try:
                    time.sleep(min(float(error.headers.get("Retry-After", "")), 60))
                except ValueError:
                    time.sleep(5)
                continue
        try:
            return status, json.loads(raw)
        except ValueError:
            return status, None


def secret(name):
    value = os.environ.get(name, "")
    if not value:
        raise Fail(f"{name} is not set")
    return value


def show(ref, path):
    """A file at a git ref, or in the checked-out tree when ref is None."""
    if ref is None:
        return (ROOT / path).read_text()
    out = subprocess.run(["git", "show", f"{ref}:{path}"], cwd=ROOT, capture_output=True, text=True, check=False)
    if out.returncode:
        raise Fail(f"no {path} at {ref}: {out.stderr.strip()}")
    return out.stdout


def release_of(version):
    """The api and ui image tags of release vX.Y.Z, and the versions its placeholders take, from docker-bake.hcl at
    that tag."""
    hcl = show(f"v{version}", "docker-bake.hcl")
    with tempfile.TemporaryDirectory() as tmp:
        Path(tmp, "docker-bake.hcl").write_text(hcl)
        bake = subprocess.run(["docker", "buildx", "bake", "-f", "docker-bake.hcl", "--print", "release"], cwd=tmp,
                              capture_output=True, text=True, check=False)
    if bake.returncode:
        raise Fail(f"docker buildx bake --print failed: {bake.stderr.strip()[-500:]}")
    targets = json.loads(bake.stdout)["target"]
    tags = {flavor: targets[flavor]["tags"][0] for flavor in ("api", "ui")}
    for flavor, tag in tags.items():
        if not re.fullmatch(rf"[^:]+:{flavor}-{re.escape(version)}-comfyui\d+\.\d+\.\d+-\S+", tag):
            raise Fail(f"docker-bake.hcl at v{version} gives {tag}, not a {flavor} tag of {version}")
    args = targets["api"]["args"]
    cuda = re.fullmatch(r"cu(\d+)(\d)", args["TORCH_CUDA"])
    if not cuda:
        raise Fail(f"docker-bake.hcl at v{version} gives TORCH_CUDA {args['TORCH_CUDA']}, not a CUDA build")
    # Python as its minor, as in the tag; CUDA from TORCH_CUDA (cu134 is 13.4).
    values = {"comfyui": args["COMFYUI_VERSION"].removeprefix("v"),
              "python": ".".join(args["PYTHON_VERSION"].split(".")[:2]),
              "torch": args["TORCH_VERSION"], "cuda": f"{cuda[1]}.{cuda[2]}"}
    return tags, values


def sources(ref):
    """templates.json and every README it names, at ref, or in the checked-out tree when ref predates
    templates/."""
    if subprocess.run(["git", "cat-file", "-e", f"{ref}:templates"], cwd=ROOT, capture_output=True,
                      check=False).returncode:
        print(f"{ref} predates templates/: templates.json and the READMEs come from the checked-out tree")
        ref = None
    data = json.loads(show(ref, "templates/templates.json"))
    files = {e["readme"]: show(ref, e["readme"]) for e in data["runpod"] + data["vast"] if "readme" in e}
    return data, files


def hard_coded(data, files):
    """Each version the data file, or a README it names, writes out instead of a placeholder."""
    problems = [f"templates/templates.json: \"{e['name']}\" writes a version out: use a placeholder"
                for e in data["runpod"] + data["vast"] if NAME_VERSION.search(e["name"])]
    problems += [f"{path} names {match[0]}: use a placeholder" for path, text in files.items()
                 for match in README_VERSION.finditer(text)]
    return problems


def fill(text, values, where):
    """text with each placeholder replaced by the release's version of it."""
    def value(match):
        if match[1] not in values:
            raise Fail(f"{where}: unknown placeholder {match[0]} (known: {', '.join(values)})")
        return values[match[1]]

    return PLACEHOLDER.sub(value, text)


def any_version(name):
    """A pattern that matches name with any version in each placeholder."""
    parts = PLACEHOLDER.split(name)
    return re.compile("".join(r"\d+(?:\.\d+)*" if i % 2 else re.escape(part) for i, part in enumerate(parts)))


def prepare(entry, files, values):
    """A data file entry with its name and README filled in for the release (text: None for no README), and the
    pattern that finds its template by name on any version."""
    return entry | {"name": fill(entry["name"], values, "templates/templates.json"),
                    "pattern": any_version(entry["name"]),
                    "text": fill(files[entry["readme"]], values, entry["readme"]) if "readme" in entry else None}


def version_of(image):
    """(X, Y, Z) of one of this repo's image tags ({flavor}-X.Y.Z-comfyui...), or None for another image."""
    match = re.search(r"(?:^|:)(?:api|ui)-(\d+)\.(\d+)\.(\d+)-comfyui", image or "")
    return tuple(map(int, match.groups())) if match else None


def held(current, target, forward_only):
    """Why a template stays where it is, or None: with forward_only, it is on a newer version than the release."""
    now, release = version_of(current), version_of(target)
    if forward_only and now and release and now > release:
        return (f"on {'.'.join(map(str, now))}, newer than the release: left alone (a release's run never moves a "
                "template back)")
    return None


def on_hub(tags):
    for tag in tags.values():
        repository, name = tag.split(":", 1)
        status, _ = http("GET", HUB.format(*repository.split("/", 1), name))
        if status != 200:
            raise Fail(f"{tag} is not on Docker Hub (HTTP {status}): the release adds it; check its build run")
        print(f"{tag}: on Docker Hub")


def report(item, apply):
    """Print what the plan does with a template; True when it is to change now."""
    if item["held"]:
        print(f"{item['label']}: {item['held']}")
    elif not item["changes"]:
        print(f"{item['label']}: up to date")
    else:
        print(f"{item['label']}: {'; '.join(item['changes'])}{'' if apply else ' (dry run: not changed)'}")
    return apply and bool(item["changes"])


def runpod_query(key, query, variables, what):
    status, out = http("POST", RUNPOD, key, {"query": query, "variables": variables})
    if status != 200 or not isinstance(out, dict) or out.get("errors") or not out.get("data"):
        raise Fail(f"{what} failed (HTTP {status}; the response is not printed)")
    return out["data"]


def port_numbers(ports):
    """The port numbers of a RunPod ports field ("8188/http,22/tcp", or a list of them)."""
    items = ports.split(",") if isinstance(ports, str) else ports or []
    return {item.strip().split("/")[0] for item in items if item.strip()}


def runpod_labels(entry, template):
    """The port labels the template moves to, as {port: name}: the data file's port_labels, or the ones it has
    when the data file names none. A label for a port the template does not expose stops the run."""
    if "port_labels" not in entry:
        return {str(c["port"]): c["name"] for c in template.get("portsConfig") or []}
    labels = {str(port): name for port, name in entry["port_labels"].items()}
    stray = sorted(set(labels) - port_numbers(template["ports"]))
    if stray:
        raise Fail(f"RunPod {template['id']}: port_labels names {', '.join(stray)}, which it does not expose")
    return labels


def runpod_plan(key, entries, tags, forward_only):
    """One item per entry, from a fresh read: the template, the name, image and README it moves to, what
    changes."""
    rows = {t["id"]: t for t in runpod_query(key, RUNPOD_READ, {}, "RunPod read")["myself"]["podTemplates"]}
    plan = []
    for entry in entries:
        template = rows.get(entry["id"])
        if template is None:
            raise Fail(f"no template {entry['id']} in this RunPod account")
        image = tags[entry["flavor"]]
        text = template["readme"] if entry["text"] is None else entry["text"]
        labels = runpod_labels(entry, template)
        item = {"label": f"RunPod {template['id']} \"{template['name']}\"", "name": entry["name"], "readme": text,
                "template": template, "image": image, "labels": labels, "changes": [],
                "held": held(template["imageName"], image, forward_only)}
        if not item["held"]:
            if template["name"] != entry["name"]:
                item["changes"].append(f"name -> \"{entry['name']}\"")
            if template["imageName"] != image:
                item["changes"].append(f"image {template['imageName']} -> {image}")
            # RunPod stores a README without its trailing newline.
            if (text or "").rstrip() != (template["readme"] or "").rstrip():
                item["changes"].append(f"README -> {entry['readme']}")
            if labels != runpod_labels({}, template):
                item["changes"].append(f"port labels -> {', '.join(f'{p}={n}' for p, n in labels.items())}")
        plan.append(item)
    return plan


def runpod(entries, tags, forward_only):
    """The RunPod plan, from a fresh read, and the function that carries it out."""
    key = secret("RUNPOD_API_KEY")
    plan = runpod_plan(key, entries, tags, forward_only)

    def move(apply):
        for item in plan:
            if not report(item, apply):
                continue
            template = item["template"]
            # A field read back as null is left out, as runpodctl leaves an empty one out.
            fields = {k: template[k] for k in RUNPOD_FIELDS if template.get(k) is not None} | {
                "name": item["name"], "env": template["env"] or [], "imageName": item["image"],
                "readme": item["readme"],
                "portsConfig": [{"port": port, "name": name} for port, name in item["labels"].items()]}
            runpod_query(key, RUNPOD_SAVE, {"input": fields}, f"{item['label']}: save")
            print(f"{item['label']}: saved")
        if apply:
            left = [i["template"]["id"] for i in runpod_plan(key, entries, tags, forward_only) if i["changes"]]
            if left:
                raise Fail(f"read back after saving, still not on the name, tag, README or port labels: {left}")
            print("RunPod: read back, every template on its name and tag")

    return plan, move


def vast_rows(key, user):
    """This account's vast.ai templates that are not deleted, from a fresh read."""
    query = urllib.parse.urlencode({"select_cols": '["*"]', "select_filters": json.dumps({"creator_id": {"eq": user}})})
    status, out = http("GET", f"{VAST}/api/v0/template/?{query}", key)
    if status != 200 or not isinstance(out, dict) or not out.get("success"):
        raise Fail(f"vast.ai search failed (HTTP {status}; the response is not printed)")
    return [t for t in out["templates"] if t.get("creator_id") == user and not t.get("deleted_at")]


def vast_plan(key, user, entries, tags, forward_only):
    """One item per entry, from a fresh read: the template its name finds on any version, the name, image, tag and
    README it moves to, what changes, and the older version a failed run left beside it (stale)."""
    rows = vast_rows(key, user)
    plan, claimed = [], set()
    for entry in entries:
        found = [t for t in rows if entry["pattern"].fullmatch(t["name"])]
        stale = None
        if len(found) == 2:
            for old, new in (found, found[::-1]):
                if new.get("created_from_id") == old["id"]:
                    stale, found = old, [new]
                    break
        if len(found) != 1:
            raise Fail(f"{len(found)} templates named \"{entry['name']}\" on some version (ids "
                       f"{[t['id'] for t in found]}), expected one: delete the stale ones and run again")
        template = found[0]
        ids = {t["id"] for t in (template, stale) if t}
        if ids & claimed:
            raise Fail(f"\"{template['name']}\" (id {template['id']}) matches two names in templates.json")
        claimed |= ids
        image, tag = tags[entry["flavor"]].split(":", 1)
        if entry["text"] is None and template["readme_hash"]:
            raise Fail(f"\"{template['name']}\" has a README and the data file names none: an edit would drop it")
        item = {"label": f"vast.ai \"{template['name']}\" (id {template['id']})", "name": entry["name"],
                "readme": entry["text"], "template": template, "image": image, "tag": tag, "changes": [],
                "stale": stale, "held": held(template["tag"], tag, forward_only)}
        if item["held"] and stale:
            raise Fail(f"2 templates named \"{template['name']}\" (ids {stale['id']}, {template['id']}) and the "
                       "newer is on a newer version than the release: delete the stale one and run again")
        if not item["held"]:
            if template["name"] != entry["name"]:
                item["changes"].append(f"name -> \"{entry['name']}\"")
            if (template["image"], template["tag"]) != (image, tag):
                item["changes"].append(f"image {template['image']}:{template['tag']} -> {image}:{tag}")
            if entry["text"] is not None and hashlib.md5(entry["text"].encode()).hexdigest() != template["readme_hash"]:
                item["changes"].append(f"README -> {entry['readme']}")
        plan.append(item)
    return plan


def vast_confirm(key, user, template_id, name, image, tag):
    """Before a template is deleted: the one kept reads back, not deleted, with its name on image:tag."""
    row = next((t for t in vast_rows(key, user) if t["id"] == template_id), None)
    if row is None or (row["name"], row["image"], row["tag"]) != (name, image, tag):
        found = "is not there" if row is None else f"is \"{row['name']}\" on {row['image']}:{row['tag']}"
        raise Fail(f"id {template_id} {found}, not \"{name}\" on {image}:{tag}: nothing deleted")


def vast_delete(key, template_id, what):
    status, out = http("DELETE", f"{VAST}/api/v0/template/", key, {"template_id": template_id})
    if status != 200 or not isinstance(out, dict) or not out.get("success"):
        raise Fail(f"{what} (HTTP {status}; the response is not printed)")


def vast(entries, tags, forward_only):
    """The vast.ai plan, from a fresh read, and the function that carries it out."""
    key = secret("VAST_API_KEY")
    status, out = http("GET", f"{VAST}/api/v0/users/current/", key)
    if status != 200 or not isinstance(out, dict) or "id" not in out:
        raise Fail(f"vast.ai user read failed (HTTP {status}; the response is not printed)")
    user = out["id"]
    plan = vast_plan(key, user, entries, tags, forward_only)

    def move(apply):
        for item in plan:
            template, label = item["template"], item["label"]
            if item["stale"]:
                stale = item["stale"]["id"]
                note = f"{label}: id {stale}, the version id {template['id']} was made from, left by an earlier run"
                if not apply:
                    print(f"{note} (dry run: not deleted)")
                else:
                    vast_confirm(key, user, template["id"], template["name"], template["image"], template["tag"])
                    vast_delete(key, stale, f"{note}: not deleted")
                    print(f"{note}: deleted")
            if not report(item, apply):
                continue
            filters = template["extra_filters"]
            if isinstance(filters, str):
                filters = json.loads(filters or "{}")
            fields = {k: template.get(k) for k in VAST_FIELDS} | {
                "id": template["id"], "hash_id": template["hash_id"], "name": item["name"], "image": item["image"],
                "tag": item["tag"], "readme": item["readme"], "extra_filters": filters or {}}
            status, out = http("PUT", f"{VAST}/api/v1/template/", key, fields)
            if status != 200 or not isinstance(out, dict) or not out.get("success"):
                raise Fail(f"{label}: edit failed (HTTP {status}; the response is not printed)")
            new = (out.get("template") or {}).get("id", template["id"])
            if new == template["id"]:
                print(f"{label}: the edit kept the id")
                continue
            vast_confirm(key, user, new, item["name"], item["image"], item["tag"])
            vast_delete(key, template["id"], f"{label}: the new version is id {new}, the old one not deleted")
            print(f"{label}: now id {new}, old id {template['id']} deleted")
        if apply:
            left = [i["name"] for i in vast_plan(key, user, entries, tags, forward_only) if i["changes"] or i["stale"]]
            if left:
                raise Fail(f"read back after the edits, still not on the name, tag or README, or two of a name: {left}")
            print("vast.ai: read back, every template on its name and tag, one per name")

    return plan, move


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("version", help="the released version, X.Y.Z")
    parser.add_argument("--apply", action="store_true", help="change the templates (default: only print)")
    parser.add_argument("--forward-only", action="store_true",
                        help="leave a template on a newer version than the release where it is (a release's run)")
    parser.add_argument("--data-ref", metavar="REF",
                        help="read templates.json and the READMEs at this git ref instead of the release tag (a manual "
                             "run, when the list changed after the release)")
    args = parser.parse_args()
    if not re.fullmatch(r"\d+\.\d+\.\d+", args.version):
        print(f"FAIL: version {args.version!r} is not X.Y.Z")
        return 1
    try:
        tags, values = release_of(args.version)
        data, files = sources(args.data_ref or f"v{args.version}")
        problems = hard_coded(data, files)
        for problem in problems:
            print(f"FAIL: {problem}")
        if problems:
            print("FAIL: no template read or changed")
            return 1
        entries = {platform: [prepare(e, files, values) for e in data[platform]] for platform in ("runpod", "vast")}
        on_hub(tags)
    except ERRORS as error:
        print(f"FAIL: {type(error).__name__}: {error}")
        return 1
    # Both platforms are read and planned before any template changes. A platform that cannot be read is left
    # alone and the other one still moves.
    failed = False
    moves = []
    for name, read, platform in (("RunPod", runpod, "runpod"), ("vast.ai", vast, "vast")):
        try:
            _, move = read(entries[platform], tags, args.forward_only)
        except ERRORS as error:
            print(f"FAIL {name}: {type(error).__name__}: {error}")
            failed = True
            continue
        moves.append((name, move))
    for name, move in moves:
        try:
            move(args.apply)
        except ERRORS as error:
            print(f"FAIL {name}: {type(error).__name__}: {error}")
            failed = True
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
