"""Build static DocC using the installed Swift/DocC tools; no package plugins."""
import argparse
import json
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile

MODULES = ['VersionedModels']
BASE_PATH = 'swift-versioned-models'
# Manifest platform -> (triple operating system, SDK name).
SIMULATORS = {"ios": ("ios", "iphonesimulator"), "tvos": ("tvos", "appletvsimulator"),
              "watchos": ("watchos", "watchsimulator"), "visionos": ("xros", "xrsimulator")}
HIDDEN_KINDS = {"swift.extension"}


def extract_graphs(arguments):
    # SwiftPM extracts symbol graphs with the package's real graph and settings.
    extraction = subprocess.check_output(["swift", "package"] + arguments + ["dump-symbol-graph"], text=True, timeout=600)
    print(extraction, end="")
    locations = [line.removeprefix("Files written to ") for line in extraction.splitlines() if line.startswith("Files written to ")]
    if len(locations) != 1:
        raise ValueError("SwiftPM did not identify one symbol graph output directory")
    return Path(locations[0])


def declared_platforms():
    """Non-macOS Apple platforms with declared minimums, read from the current manifest on every run."""
    manifest = json.loads(subprocess.check_output(["swift", "package", "dump-package"], text=True, timeout=120))
    return [(entry["platformName"], entry["version"]) for entry in manifest.get("platforms", [])
            if entry.get("platformName") in SIMULATORS]


def simulator_arguments(name, floor, scratch):
    operating_system, sdk_name = SIMULATORS[name]
    architecture = platform.machine()
    if architecture not in ("arm64", "x86_64"):
        raise ValueError("Unsupported simulator host architecture: " + architecture)
    sdk = subprocess.check_output(["xcrun", "--sdk", sdk_name, "--show-sdk-path"], text=True, timeout=60).strip()
    if not sdk or not Path(sdk).is_dir():
        raise ValueError("xcrun did not identify a " + sdk_name + " SDK directory")
    return ["--triple", architecture + "-apple-" + operating_system + floor + "-simulator", "--sdk", sdk,
            "--scratch-path", str(scratch)]


def module_graphs(directory, module):
    return list(directory.glob(module + ".symbols.json")) + list(directory.glob(module + "@*.symbols.json"))


def public_symbols(graphs):
    """Maps each module's public symbols, by precise identifier, to readable names across every platform graph."""
    symbols = {module: {} for module in MODULES}
    for target, directory in graphs.items():
        for module in MODULES:
            matches = module_graphs(directory, module)
            if not matches:
                raise ValueError("No public " + target + " symbol graph for " + module)
            for path in matches:
                for symbol in json.loads(path.read_text())["symbols"]:
                    if symbol.get("accessLevel") in ("public", "open") and symbol["kind"]["identifier"] not in HIDDEN_KINDS:
                        name = "/".join(symbol.get("pathComponents") or [symbol["identifier"]["precise"]])
                        symbols[module][symbol["identifier"]["precise"]] = module + "/" + name
    return symbols


def validate_site(site, symbols):
    """Requires every module page and a rendered page, by DocC's external identifier, for every public symbol of any platform graph."""
    data = site / "data" / "documentation"
    rendered = {}
    for path in data.rglob("*.json") if data.is_dir() else []:
        page = path.relative_to(data).with_suffix("").as_posix()
        if (site / "documentation" / page / "index.html").is_file():
            identifier = json.loads(path.read_text()).get("metadata", {}).get("externalID")
            if identifier:
                rendered[identifier] = page
    problems = [module for module in MODULES
                if not (data / (module.lower() + ".json")).is_file() or not (site / "documentation" / module.lower() / "index.html").is_file()]
    for module in MODULES:
        names = symbols.get(module, {})
        # Readable names identify the symbol; the precise identifier distinguishes overloads.
        problems += [names[identifier] + " (" + identifier + ")" for identifier in names if identifier not in rendered]
    if problems:
        raise ValueError("Documentation site is missing " + str(len(problems)) + " page(s): " + ", ".join(sorted(problems)[:20]))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if args.output.exists():
        raise ValueError("Documentation output already exists; choose a fresh output")
    args.output.parent.mkdir(parents=True, exist_ok=True)
    scratch = Path(tempfile.mkdtemp(prefix="docc-", dir=args.output.parent))
    try:
        subprocess.run(["swift", "build"], check=True, timeout=600)
        # Host graphs omit API behind other platforms' conditions; extract each declared simulator platform too.
        graphs = {"macos": extract_graphs([])}
        platforms = declared_platforms()
        for name, floor in platforms:
            graphs[name] = extract_graphs(simulator_arguments(name, floor, scratch / (name + "-build")))
        symbols = public_symbols(graphs)
        archives = []
        for module in MODULES:
            selected = scratch / module
            for target, directory in graphs.items():
                platform_graphs = selected / target
                platform_graphs.mkdir(parents=True)
                for path in module_graphs(directory, module):
                    shutil.copyfile(path, platform_graphs / path.name)
            catalog = Path("Documentation/" + module + ".docc")
            if not catalog.is_dir():
                raise ValueError("Expected documentation catalog: " + str(catalog))
            archive = scratch / (module + ".doccarchive")
            subprocess.run(["xcrun", "docc", "convert", str(catalog), "--additional-symbol-graph-dir", str(selected),
                            "--output-path", str(archive), "--hosting-base-path", BASE_PATH,
                            "--transform-for-static-hosting", "--warnings-as-errors"], check=True, timeout=600)
            archives.append(archive)
        site = scratch / "site"
        if len(archives) == 1:
            shutil.copytree(archives[0], site)
        else:
            subprocess.run(["xcrun", "docc", "merge"] + [str(path) for path in archives]
                           + ["--output-path", str(site)], check=True, timeout=600)
        validate_site(site, symbols)
        destination = "/" + BASE_PATH.strip("/") + "/documentation/" + (MODULES[0].lower() + "/" if len(MODULES) == 1 else "")
        (site / "index.html").write_text('<!doctype html><meta charset="utf-8"><meta http-equiv="refresh" content="0;url=' + destination + '"><a href="' + destination + '">Documentation</a>\n')
        (site / ".nojekyll").touch()
        try:
            shutil.copytree(site, args.output)
        except BaseException:
            shutil.rmtree(args.output, ignore_errors=True)
            raise
        print(json.dumps({"base_path": BASE_PATH, "modules": MODULES, "platforms": [name for name, _ in platforms], "output": str(args.output)}))
    finally:
        shutil.rmtree(scratch)


if __name__ == "__main__":
    main()
