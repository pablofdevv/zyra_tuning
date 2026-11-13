# zyra_tuning

Sistema de tuning de vehículos para FiveM (ESX o QB-Core) con talleres gestionables, menú NUI, solicitudes de tuning entre jugadores, misiones y códigos de descuento.

## Características

- Menú NUI de tuning de vehículos (`html/ui.html`) con categorías de modificaciones, configuradas en `config/config.tuningmenu.lua`, `config/config.installationparts.lua` y `config/config.vehicles.lua`.
- Modificaciones personalizadas en `config/config.custommods.lua` y `server/custom_mods/`, incluido el swap de motor (`client/client.engineswaps.lua`, `server/custom_mods/mod.engine_swap.lua`).
- Control de postura (stance) con `Config.UseStanceSystem`.
- Gestión de talleres (`client/client.bossmenu.lua`, `html/css/management.css`): contratar, despedir, cambiar grado, bonificar, depositar, retirar, facturar y anunciar. Los movimientos se registran en Discord mediante webhooks.
- Solicitudes de tuning entre jugadores: enviar, aceptar y rechazar.
- Misiones (`client/client.missions.lua`, `config/config.missions.lua`).
- Códigos de descuento, con comandos de administración para generarlos y eliminarlos (`Config.AdminDiscountCodesCommand`).
- Traducciones en `config/config.translation.lua` y `config/translation.json`, con `Config.Language` (por defecto `ES`).
- Opcionalmente, ox_target o qb-target para interacción con los puntos del taller (`Config.TargetResource`).

## Dependencias

Declaradas en `fxmanifest.lua`:

- `mysql-async` (`@mysql-async/lib/MySQL.lua`).
- `dependency '/assetpacks'`.

Usadas por el código:

- ESX (`es_extended`) o QB-Core (`qb-core`). Se detecta en `config/config.lua` (`Config.Core`).
- MySQL: el código usa tanto `MySQL.Async.*` como `MySQL.query.await`. El segundo es la API de `oxmysql`. Revisa qué recurso de MySQL tienes instalado.
- Opcional: `ox_target` o `qb-target`, `zyra_notify` o `zyra_notifyv2` (notificaciones).
- Hay eventos de llaves para Qbox (`zyra_tuning:qbxGiveKeys`, `zyra_tuning:qbxRemoveKeys`). No se ha verificado su funcionamiento.

## Requisitos previos

- Servidor ESX o QB-Core.
- Base de datos MySQL con la tabla de vehículos de tu framework (`owned_vehicles` en ESX o `player_vehicles` en QB).
- Columna `tuning_data` en la tabla de vehículos. El recurso no la crea.

## Instalación

1. Copia la carpeta `zyra_tuning` en tu carpeta `resources`.
2. Añade la columna `tuning_data` a `owned_vehicles` (ESX) o `player_vehicles` (QB). El nombre está en `SV.Database` (`config/config.server.lua`).
3. Rellena los webhooks: copia los valores de `config.example.lua` en `SV.Webhooks` dentro de `config/config.server.lua`, sustituyendo los `XXXX` por tus URLs.
4. En `server.cfg`:

```
ensure <tu_framework>
ensure mysql-async
ensure zyra_tuning
```

5. El recurso crea automáticamente la tabla `zyra_business` al arrancar (`MySQL.ready` en `server/server.lua`).

## Configuración

Archivos principales de `config/`:

- `config.lua`: framework, idioma, sistema de postura, comandos de descuento y valores generales.
- `config.client.lua`: interacción, objetivos (`Config.TargetResource`) y notificaciones.
- `config.server.lua`: nombres de tablas y columnas (`SV.Database`), webhooks y textos de los webhooks (`SV.WebhookText`). Los webhooks llevan placeholders `XXXX` que hay que sustituir.
- `config.tuningmenu.lua`, `config.installationparts.lua`, `config.vehicles.lua`, `config.custommods.lua`: menú, piezas y vehículos.
- `config.missions.lua`: misiones.
- `config.translation.lua` y `translation.json`: textos en varios idiomas.

## Uso

- Los puntos de tuning, talleres y misiones se configuran en los archivos de `config/`.
- El menú se abre desde los puntos configurados.
- Eventos de servidor (prefijo `zyra_tuning:`) definidos en `server/server.lua`. Por ejemplo: `sendTuneRequest`, `acceptTuneRequest`, `payBill`, `withdraw`, `deposit`, `startMission`.

## Estructura

```
zyra_tuning/
├── fxmanifest.lua
├── config/          Configuración (ver arriba)
├── client/          Cliente: menú, funciones, talleres, misiones, postura y localizador
├── server/          Servidor: lógica principal, webhooks y modificaciones personalizadas
│   └── custom_mods/
├── html/            Interfaz NUI (ui.html, css/, js/, icons/, peds/)
├── audioconfig/     Archivos de audio de motores (.rel)
├── sfx/             Paquetes de sonido (.awc)
├── meta/            Archivos meta de colores de carrocería
├── stream/          Texturas de rampas de pintura (.ytd)
└── config.example.lua   Plantilla de webhooks
```

## Limitaciones y estado

- No se ha probado en un servidor FiveM. La instalación no está verificada.
- Los paquetes de sonido de motores (`audioconfig/` y `sfx/`) proceden de terceros. Sus enlaces aparecen como comentarios en `fxmanifest.lua`, de gta5-mods. No se ha verificado su licencia.
- Los webhooks de `config/config.server.lua` son placeholders (`XXXX`) y deben sustituirse.
- El código usa `MySQL.Async.*` y `MySQL.query.await`, pero el manifiesto solo declara `mysql-async`.
- `server/version_check.lua` tiene la comprobación de versión desactivada.
- Recurso grande: unas 11.800 líneas de código entre servidor, cliente y configuración.

## Licencia

El propietario todavía no ha definido la licencia de este recurso. Los paquetes de sonido de terceros tienen sus propias condiciones, que no se han verificado.
