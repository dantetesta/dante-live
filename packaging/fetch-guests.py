#!/usr/bin/env python3
"""Pinned native WebRTC and HTTPS tunnel. No account or credentials in this bundle."""
import hashlib,json,os,pathlib,re,shutil,subprocess,tarfile,urllib.request
root=pathlib.Path(__file__).resolve().parent.parent
lock=json.loads((root/"packaging/guests-lock.json").read_text())
base=root/"vendor/guest-runtime";base.mkdir(parents=True,exist_ok=True)
app=root/os.environ.get("DANTE_BUILD_DIR","build")/"Dante Live.app"
def fetch(url,path,digest):
    if not path.exists():
        tmp=path.with_suffix(".download");urllib.request.urlretrieve(url,tmp);tmp.replace(path)
    if hashlib.sha256(path.read_bytes()).hexdigest()!=digest:raise SystemExit("Guest dependency checksum mismatch")
w=lock["webrtc"];archive=root/"vendor/livekit-webrtc/LiveKitWebRTC.xcframework.zip"
archive.parent.mkdir(parents=True,exist_ok=True);fetch(w["url"],archive,w["sha256"])
framework=base/"LiveKitWebRTC.xcframework/macos-arm64_x86_64/LiveKitWebRTC.framework"
if not framework.exists(): subprocess.run(["ditto","-x","-k",str(archive),str(base)],check=True)
target=app/"Contents/Frameworks/LiveKitWebRTC.framework"
if target.exists():shutil.rmtree(target)
shutil.copytree(framework,target,symlinks=True)
for p in sorted(target.rglob("*"),key=lambda p:len(p.parts),reverse=True):
    if p.name in ("Headers","Modules","_CodeSignature"):
        if p.is_symlink():p.unlink()
        elif p.is_dir():shutil.rmtree(p)
binaries=[]
t=lock["tunnel"]
# Upstream 2026.10.1 macOS binaries target 15.0. Rebuild the pinned source with
# the supported Go toolchain and an explicit Sonoma target; never patch Mach-O.
# Go resolves the shared vendor symlink before looking up overlay paths.
source=(root/"vendor/cloudflared-source").resolve()
if not source.exists():subprocess.run(["git","clone","--depth","1","--branch",t["version"],"https://github.com/cloudflare/cloudflared.git",str(source)],check=True)
if subprocess.check_output(["git","-C",str(source),"rev-parse","HEAD"],text=True).strip()!=t["source_commit"]:raise SystemExit("Unexpected cloudflared source commit")
if subprocess.check_output(["git","-C",str(source),"status","--porcelain"],text=True).strip():raise SystemExit("Modified cloudflared source")
# Guest invitations only use a loopback HTTP origin. Omit the unrelated
# Hello World server's bundled demonstration key and its self-signed trust
# anchor. Go overlays leave the verified upstream checkout untouched.
tls=source/"tlsconfig"
overlay_dir=app.parent/"guest-overlay"
overlay_dir.mkdir(parents=True,exist_ok=True)
(overlay_dir/"hello_ca.go").write_text('''// Dante Live intentionally disables cloudflared's demo server.
package tlsconfig

import (
    "crypto/tls"
    "errors"
)

func GetHelloCertificate() (tls.Certificate, error) {
    return tls.Certificate{}, errors.New("cloudflared demo server disabled in Dante Live")
}
''')
origin=(tls/"origin_ca.go").read_text()
start=origin.index("\t// Finally, add the Hello certificate")
end=origin.index("\treturn certPool, nil",start)
if "certPool.AddCert(helloCert)" not in origin[start:end]:
    raise SystemExit("Unexpected cloudflared demo trust configuration")
(overlay_dir/"origin_ca.go").write_text("// Dante Live: omit the Hello World trust anchor.\n"+origin[:start]+origin[end:])
replacements={str(tls/name):str(overlay_dir/name) for name in ("hello_ca.go","origin_ca.go")}
# The upstream Sentry endpoints are public, but not needed by guest invitations.
for command in ("access", "tunnel"):
    path=source/"cmd"/"cloudflared"/command/"cmd.go"
    code,count=re.subn(r'sentryDSN = "https://[^"]+"', 'sentryDSN = ""', path.read_text())
    if count!=1:
        raise SystemExit("Unexpected cloudflared reporting configuration")
    output=overlay_dir/(command+"_cmd.go")
    output.write_text("// Dante Live: omit the upstream Sentry endpoint.\n"+code)
    replacements[str(path)]=str(output)
overlay=overlay_dir/"overlay.json"
overlay.write_text(json.dumps({"Replace":replacements}))
for arch in ("arm64","amd64"):
    folder=overlay_dir/arch;folder.mkdir(exist_ok=True);binary=folder/"cloudflared"
    env=dict(os.environ,GOTOOLCHAIN=t["toolchain"],GOOS="darwin",GOARCH=arch,CGO_ENABLED="1",MACOSX_DEPLOYMENT_TARGET="14.0",CGO_CFLAGS="-mmacosx-version-min=14.0",CGO_LDFLAGS="-mmacosx-version-min=14.0",CC="clang -arch "+("x86_64" if arch=="amd64" else arch))
    subprocess.run(["go","build","-overlay",str(overlay),"-mod=readonly","-trimpath","-ldflags","-s -w -X main.Version="+t["version"],"-o",str(binary),"./cmd/cloudflared"],cwd=source,env=env,check=True)
    if re.search(rb"-----BEGIN (?:[A-Z0-9]+ )?PRIVATE KEY-----\s+[A-Za-z0-9+/]{32}",binary.read_bytes()):
        raise SystemExit("Unexpected private key marker in the guest helper")
    binaries.append(str(binary))
helpers=app/"Contents/Helpers";helpers.mkdir(exist_ok=True)
subprocess.run(["lipo","-create",*binaries,"-output",str(helpers/"cloudflared")],check=True)
resources=app/"Contents/Resources/GuestWeb"
if resources.exists():shutil.rmtree(resources)
shutil.copytree(root/"Sources/GuestWeb",resources)
licenses=app/"Contents/Resources/Licenses"
shutil.copy2(base/"LiveKitWebRTC.xcframework/LICENSE",licenses/"WebRTC-BSD.txt")
shutil.copy2(source/"LICENSE",licenses/"cloudflared-LICENSE.txt")
print("Pinned Universal 2 guest runtime embedded")
