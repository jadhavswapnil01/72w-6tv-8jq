# Fix all import case sensitivity issues
# Replace 'services/' with 'Services/' in all Dart files

$files = Get-ChildItem -Path "lib" -Filter "*.dart" -Recurse

foreach ($file in $files) {  
    $content = Get-Content $file.FullName -Raw
    $fixed = $content -replace "import 'package:tourist_safety/services/", "import 'package:tourist_safety/Services/"
    
    if ($content -ne $fixed) {
        Write-Host "Fixing: $($file.FullName)"
        Set-Content -Path $file.FullName -Value $fixed -NoNewline
    }
}

Write-Host "Done! All import statements fixed."
