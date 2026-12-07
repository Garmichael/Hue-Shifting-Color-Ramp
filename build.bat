@echo off
setlocal

rem Builds dist\<name>-<version>.aseprite-extension from package.json + the Lua script.
rem An .aseprite-extension is just a zip with package.json at its root.

cd /d "%~dp0"

set "FILES=package.json HueShiftedRamp.lua LICENSE README.md"

for %%F in (%FILES%) do (
  if not exist "%%F" (
    echo ERROR: missing %%F
    exit /b 1
  )
)

rem Read name and version from package.json
for /f "usebackq delims=" %%A in (`powershell -NoProfile -Command "$p = Get-Content -Raw package.json | ConvertFrom-Json; '{0}-{1}' -f $p.name, $p.version"`) do set "PKG=%%A"
if not defined PKG (
  echo ERROR: could not read name/version from package.json
  exit /b 1
)

set "OUT=dist\%PKG%.aseprite-extension"

if not exist dist mkdir dist
if exist "%OUT%" del /q "%OUT%"

rem Windows 10+ ships bsdtar, which can write zip archives
tar --format=zip -cf "%OUT%" %FILES%
if errorlevel 1 (
  echo ERROR: packaging failed
  exit /b 1
)

echo Built %OUT%
endlocal
