# Ramas y versiones

## Ramas

| Rama | Para que | Sale de | Entra en |
|---|---|---|---|
| `main` | Lo publicado. Cada commit es una version que ya tiene su Release. | — | — |
| `develop` | Lo que va a la proxima version. Siempre compila y pasa las pruebas. | `main` | `release/*` |
| `feature/<nombre>` | Una funcion o un cambio. | `develop` | `develop` |
| `release/<version>` | Preparar una version: subir el numero, probar y publicar. | `develop` | `main` y `develop` |
| `hotfix/<version>` | Arreglo urgente sobre lo publicado. | `main` | `main` y `develop` |

Todo entra por pull request. `main` solo recibe `release/*` y `hotfix/*`.

## Numeros de version

- `CFBundleShortVersionString` en `Info.plist` es el numero que se ve: `0.2.0`, `0.2.0-beta`, `1.0.0`.
- `CFBundleVersion` es un entero que sube en cada version publicada. Las actualizaciones comparan este numero.
- La etiqueta de git es `v` mas el numero que se ve: `v0.2.0-beta`.

## Publicar una version

1. Desde `develop`, crea `release/<version>`.
2. En `Info.plist`, cambia `CFBundleShortVersionString` y sube `CFBundleVersion` en uno.
3. Escribe las novedades en `CHANGELOG.md`, en una seccion `## <version>`. Es lo que ve la gente en la ventana de
   actualizacion, en Ajustes > Actualizaciones y en el Release.
4. Ejecuta:

        Tools/release.sh

   El script arma el DMG, lo firma para las actualizaciones, crea el Release en GitHub con el DMG,
   agrega la version a `appcast.xml` y hace commit de ese cambio.
5. Abre un pull request de `release/<version>` a `main` y fusionalo. Las apps instaladas ven la version
   nueva cuando `appcast.xml` llega a `main`, porque lo leen de ahi.
6. Fusiona `main` de vuelta en `develop`.

## La clave de las actualizaciones

Las actualizaciones van firmadas con una clave EdDSA que vive en el llavero de la Mac que publica
(cuenta `muesca`). Su parte publica esta en `Info.plist` como `SUPublicEDKey`. Sin esa clave no se
puede publicar una version que las apps instaladas acepten, asi que hay que respaldarla:

    .build/artifacts/sparkle/Sparkle/bin/generate_keys --account muesca -x muesca-private-key

Guarda ese archivo fuera del repositorio, en un lugar seguro.
