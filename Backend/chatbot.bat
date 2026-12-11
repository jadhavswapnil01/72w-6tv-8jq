@echo off
REM Create main project folder
mkdir tourist_safety_chatbot

REM Navigate into project folder
cd tourist_safety_chatbot

REM Create root-level files
type nul > main.py
type nul > requirements.txt
type nul > .env

REM Create subfolders
mkdir config
mkdir core
mkdir tools
mkdir models
mkdir utils
mkdir api

REM Create files inside config
cd config
type nul > __init__.py
type nul > settings.py
cd ..

REM Create files inside core
cd core
type nul > __init__.py
type nul > graph.py
type nul > agents.py
cd ..

REM Create files inside tools
cd tools
type nul > __init__.py
type nul > translator.py
type nul > search.py
type nul > maps.py
type nul > news.py
type nul > wiki.py
type nul > weather.py
cd ..

REM Create files inside models
cd models
type nul > __init__.py
type nul > schemas.py
type nul > responses.py
cd ..

REM Create files inside utils
cd utils
type nul > __init__.py
type nul > llm_client.py
type nul > helpers.py
cd ..

REM Create files inside api
cd api
type nul > __init__.py
type nul > routes.py
cd ..

echo Folder structure created successfully!
pause
