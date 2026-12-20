# Construye la APK de Agro Campo apuntando al despliegue HTTPS en Azure (52-237-175-232.nip.io).
# Requisito previo: colocar android\app\google-services.json en esta carpeta.

$ErrorActionPreference = 'Stop'

if (-not (Test-Path 'android\app\google-services.json')) {
    Write-Error 'Falta android\app\google-services.json. Colocalo antes de compilar la APK.'
    exit 1
}

flutter pub get
flutter build apk --release `
  --dart-define=GATEWAY_URL=https://52-237-175-232.nip.io `
  --dart-define=KEYCLOAK_URL=https://52-237-175-232.nip.io/auth `
  --dart-define=KEYCLOAK_REALM=agro `
  --dart-define=KEYCLOAK_CLIENT_ID=agro-movil
