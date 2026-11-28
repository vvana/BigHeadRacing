@echo off
rem Deploy the WORKING COPY (current code) to the DEV server on the VDS
rem (139.100.234.166, UDP 9777 gate / 9778-9780 rooms / 9790 friends) and
rem restart it. Only the editor / play.bat talk to this server (Net.is_dev_build),
rem nobody else - so it can be updated at any moment, even with a PROTOCOL bump.
rem The TEST server (9877 + Yandex web gate 9870) and the LIVE server (9977)
rem are NOT touched here. See server/README.md.
rem Key: Desktop\shift-journal\vps_root_key.
cd /d "%~dp0"
set KEY=%USERPROFILE%\Desktop\shift-journal\vps_root_key
set DIR=/opt/bighead-dev
set SVC=bighead-dev
set USR=bighead-dev

echo === 1/3 Packing code (scripts, scenes, project.godot, assets)...
tar czf "%TEMP%\bhr_dev_code.tgz" scripts scenes project.godot assets
if errorlevel 1 goto fail

echo === 2/3 Uploading to VDS...
scp -i "%KEY%" "%TEMP%\bhr_dev_code.tgz" root@139.100.234.166:/tmp/code_dev.tgz
if errorlevel 1 goto fail

echo === 3/3 Unpacking, importing assets, restarting DEV server...
ssh -i "%KEY%" root@139.100.234.166 "systemctl stop %SVC%; cd %DIR% && tar xzf /tmp/code_dev.tgz && rm /tmp/code_dev.tgz && chown -R %USR%:%USR% %DIR% && sudo -u %USR% HOME=/home/%USR% godot --headless --path %DIR% --import >/dev/null 2>&1; systemctl start %SVC% && sleep 3 && systemctl is-active %SVC% && grep -n 'PROTOCOL :=' %DIR%/scripts/Net.gd && ss -lun | grep -E ':(9777|9790) '"
if errorlevel 1 goto fail

echo.
echo === DONE. DEV server updated. Expected above: 'active', the PROTOCOL
echo === number of the code you just uploaded, two UDP sockets 9777/9790.
pause
exit /b 0

:fail
echo.
echo === FAILED. See error above.
pause
exit /b 1
