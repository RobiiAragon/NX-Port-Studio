<p align="center">
  <img src="docs/images/hero.es.svg" alt="NX Port Studio — Tus juegos de Switch, en apps nativas para Apple" width="100%">
</p>

<p align="center">
  <a href="#primeros-pasos">Primeros pasos</a> · <a href="#qué-está-verificado">Estado verificado</a> · <a href="ROADMAP.md">Hoja de ruta</a> · <a href="CONTRIBUTING.md">Colaborar</a> · <a href="CREDITS.md">Créditos</a>
</p>

<p align="center"><a href="README.md">English</a> · <strong>Español</strong> · <a href="README.fr.md">Français</a> · <a href="README.ja.md">日本語</a> · <a href="README.zh-Hans.md">简体中文</a></p>

**Desarrollo NX Port Studio como un espacio de trabajo para macOS que convierte tus propios archivos de juegos de Nintendo Switch en apps nativas para Apple.** Selecciona un juego, prepara las herramientas y recursos, y crea una app de Mac o un port de iPhone/iPad firmado mediante Xcode.

Mi proyecto independiente está basado en [seedds/nxnative](https://github.com/seedds/nxnative). Conservo el reconocimiento al motor original, sus autores y el aviso MIT. Consulta los [créditos](CREDITS.md) y la [licencia](LICENSE).

> **1.8.0:** Studio se vuelve un lanzador: una Biblioteca de mis ports de Mac con mi cuenta de Nextendo, mis amigos y el estado de Nextendo de cada juego, avisos de amigos dentro de los juegos y Super Mario Bros. Wonder en línea en la Mac. [Notas de la versión y límites de las pruebas](docs/releases/1.8.0.md).

Incluyo **importación y exportación de partidas ZIP de JKSV** en Studio y en los nuevos ports de Mac/iPhone, conservando la partida anterior, con acceso a sus carpetas y uso de Archivos en iOS. Consulta [la transferencia de partidas y sus límites de validación](docs/save-data.md).

## Capturas de Studio

La importación reconoce ZIP/7z, subcarpetas y extensiones en mayúsculas, con extracción limitada y verificación de integridad. Los errores conocidos muestran pasos para resolverlos en los cinco idiomas de la interfaz.

Tomé estas capturas de la app funcionando en macOS, en español.

![Biblioteca — ports instalados, mi cuenta de Nextendo y el estado de Nextendo de cada juego](docs/images/es/studio-library.jpg)

En la captura de la Biblioteca cambié el nombre, la versión y el ID del juego seleccionado, y todos los iconos, por marcadores genéricos: los juegos pertenecen a sus editores.

| Nuevo port | Catálogo de servicios de Nextendo |
| :---: | :---: |
| [![Nuevo port — archivos del juego y plataforma Apple](docs/images/es/studio-new-port.jpg)](docs/images/es/studio-new-port.jpg) | [![Catálogo firmado de servicios de Nextendo](docs/images/es/studio-nextendo.jpg)](docs/images/es/studio-nextendo.jpg) |

## Del archivo a la app

- **Progreso real:** una carpeta por juego con su base, actualizaciones y DLC; etapas y errores del motor visibles.
- **Exportación iOS firmada:** todos los IPA pasan por la firma de Xcode y la verificación del perfil. La instalación es opcional después de exportar correctamente.
- **Recursos originales:** importa datos de tu propio firmware para modelos Mii, fuentes y certificados, con comprobación de versión y contenido.
- **Miis personales:** añadí una biblioteca privada en **Firmware → Importar Miis**, separada de los modelos del firmware. Probé formatos, persistencia y empaquetado Mac/iOS con registros sintéticos; falta comprobar un Mii exportado de mi consola dentro del juego. Consulta [formatos y límites](docs/reference/services.md#personal-mii-imports-are-separate-from-firmware-model-archives).
- **Controles nativos:** configuración por juego, movimiento y vibración cuando el sistema y el hardware conectado los exponen.
- **Redes con alcance claro:** LAN, puente LDN e integración Nextendo son rutas distintas, con pruebas propias.

El motor ejecuta código ARM64 reescrito del juego en Apple silicon e implementa servicios y traducción gráfica. La compatibilidad depende del juego, actualización, perfil y dispositivo exactos. Crear una app no demuestra por sí solo que el juego sea jugable.

## Más allá de la interfaz de compilación

Además de Studio, amplío el runtime y las rutas de integración:

- [Sockets Horizon](dm/host/hle_net_backend.c): traducción de direcciones/errores/flags, TCP/UDP reales y cierre/reutilización de descriptores seguros.
- [Entrada HLE bloqueante](dm/host/entry.S): publicación de registros del juego, pilas nativas y esperas que respetan pausa/reanudación.
- [TLS de Apple](dm/host/hle_ssl_apple.m): verificación de certificados/hostname y confianza por contexto; el [importador de firmware](dm/tools/nx_extract/FirmwareResources.cs) aporta CertStore original.
- [Puente LDN original](dm/host/hle_ldn.c): descubrimiento, sesiones, participantes y sincronización reales; probé Mario Kart 3.0.5 por LAN y LDN entre ports nativos Mac/iOS y mi Switch física.
- [Puente nativo de cuenta](dm/host/hle_nextendo_apple.m) y [rutas del servicio](dm/host/hle_nextendo_routes.c): manejo explícito de credenciales/identidad; OAuth limitado no se convierte en una credencial de juego.
- [Mapeo de controles](dm/host/controls_map.h) y [ruta Joy-Con de Mac](dm/host/joycon_mac.inc): layouts Nintendo/Xbox, API públicas de Apple y acceso raw calibrado en Mac. En iOS se respetan las capacidades expuestas por sus API públicas.

Cada mecanismo tiene pruebas y alcances distintos. Esto no demuestra que todos los juegos puedan jugar online.

## Qué está verificado

| Área | Evidencia actual | Alcance |
| --- | --- | --- |
| Studio en macOS | Ejecuté correctamente las pruebas de compilación, configuración, procesos, recursos y firma Xcode. | Apple silicon; Studio requiere macOS 14+. Algunos juegos necesitan funciones más recientes de macOS/Metal. |
| LAN Mac ↔ Switch | **Completé una carrera de Mario Kart 8 Deluxe 3.0.5** entre un build anterior de Mac y mi Switch física. | Es una referencia histórica con versiones coincidentes y modo LAN. No he repetido esa carrera con el candidato actual. |
| Puente LDN | El 31 de octubre probé Mario Kart 3.0.5 por LAN y LDN entre ports nativos Mac/iOS y mi Switch física. También ejecuté correctamente las pruebas de protocolo. | Corresponde a los ports anteriores a esta sincronización; me falta repetir la prueba con el nuevo motor. El puente LDN IP necesita un módulo compatible en la consola. |
| Mario Kart 8 Deluxe 4.0.1 | Completé **una carrera Mundial de Nextendo en Mac**, hasta los resultados de Excitebike, con el host actual de RC7. [Build y alcance](dm/games/0100152000022000/README.md#nextendo-race-validation-2026-11-02). | No he validado los demás modos ni online en iOS. No he repetido LAN/LDN físico con 4.0.1; los resultados de 3.0.5 siguen siendo históricos. |
| Smash 13.0.5 — Nextendo | Verifiqué la cuenta y **una ronda real de arena en Mac**. | Autoricé el certificado exacto del servicio. Siguen pendientes el rechazo por red inestable de Partida rápida y una desconexión posterior como espectador; no he validado online en iOS. |
| Splatoon 2 EUR 5.5.2 — Nextendo | El 2 de noviembre entré al **lobby online y a la cola Territorial en Mac**, después de completar el tutorial y llegar a la plaza. | Decidí dejar la prueba de partida para después porque había pocos jugadores disponibles. No he validado una partida completada, juego entre pares, LAN/LDN ni iOS para este título. |
| iPhone/iPad | Comprobé que el build firmado de Mario Kart 3.0.5 entra a salas LAN con mi Switch física, con cada dispositivo como anfitrión. | Verifiqué la entrada a la sala; aún no he validado una carrera completa en iPhone. Siguen aplicando restricciones de dispositivo, firma y plataforma. |
| Android/Windows | Los tengo planeados para después de estabilizar la base Apple. | Aún no tengo builds ni resultados de compatibilidad; ARM y x86 requieren trabajo propio. |

## Juegos con juego en línea y local

Estos son los juegos de Switch cuyos modos de red probé en ports de NX Port Studio. Cada juego elige En línea, Inalámbrico local o LAN desde sus propios menús; Nextendo necesita una cuenta vinculada. ✅ significa que completé ese paso en el juego; 🟡, que llegué al vestíbulo o a la cola pero no terminé una partida; —, que aún no lo probé.

| Juego | Versión | Nextendo en línea | LAN | Inalámbrico local (LDN) | Plataforma |
| --- | --- | --- | --- | --- | --- |
| [Mario Kart 8 Deluxe](dm/games/0100152000022000/README.md) | 4.0.1 (LAN/LDN en 3.0.5) | ✅ Una carrera Mundial completa | ✅ Una carrera completa entre la Mac y mi Switch; salas en iPhone con ambos como anfitrión | ✅ Sesiones entre Mac, iPhone y mi Switch (la consola necesita un módulo LDN compatible) | Mac; iPhone para salas locales |
| [Super Smash Bros. Ultimate](dm/games/01006A800016E000/README.md) | 13.0.5 | ✅ Una ronda de arena contra un jugador remoto | — | — | Mac |
| [Splatoon 2](dm/games/0100F8F0000A2000/README.md) (Europa) | 5.5.2 | 🟡 Vestíbulo y cola de Territorial | — | — | Mac |
| [Splatoon 3](dm/games/0100C2500FC20000/README.md) | 12.0.0 | ✅ Un turno de Salmon Run con otros jugadores | — | — | Mac |
| [Super Mario Bros. Wonder](dm/games/010015100B514000/README.md#online-nextendo) | 1.2.1 | 🟡 Entré a la sala de un amigo con otro jugador y empezamos un nivel juntos | — | — | Mac |
| [Animal Crossing: New Horizons](dm/games/01006F8002326000/README.md) | 3.0.3 | ✅ Un visitante llegó a la isla de mi Mac con un PIN Dodo; mi Mac visitó la isla de mi iPhone | — | — | Mac, iPhone |

Límites conocidos:
- **Smash:** el modo rápido rechaza la conexión por inestable, y una sesión posterior como espectador se desconectó.
- **Splatoon 2 y 3:** el emparejamiento del proveedor necesita otros jugadores buscando el mismo modo al mismo tiempo. El servidor de Splatoon 3 exige el cupo completo (8 en Territorial, 4 en Salmon Run) durante 45 segundos y luego lo baja, nunca a menos de la mitad (4 y 2). Con poca gente conectada la cola puede no avanzar, así que Salmon Run con un amigo es la forma más rápida de llegar a una partida.
- **Animal Crossing:** cada dispositivo necesita su propia cuenta Nextendo. La prueba en línea del iPhone fue en mi red de casa; todavía no he visitado otra isla desde el iPhone ni he jugado con alguien por internet desde él.
- **Super Mario Bros. Wonder:** aún no he terminado un nivel con el otro jugador.
- **iPhone:** Animal Crossing es el único juego que he jugado en línea en iPhone. Los resultados de LAN/LDN de Mario Kart son de la 3.0.5 y no los he repetido en la 4.0.1.

La nota de cada juego tiene el build exacto, las fechas y los pendientes.

## Primeros pasos

### Requisitos

- Mac con Apple silicon y macOS 14 o posterior para Studio; Xcode con Swift 6. El motor o un juego concreto pueden necesitar herramientas gráficas más recientes.
- Tus archivos de juegos y claves de consola. Las actualizaciones y DLC correspondientes van en la carpeta del mismo juego.
- Para iPhone/iPad: dispositivo físico apto, cuenta/equipo de desarrollo configurados en Xcode, emparejamiento, confianza y modo de desarrollador. Los objetivos actuales del motor utilizan iOS/iPadOS 26 y hardware A17 Pro/M-series compatible; revisa las notas del juego.

### Compilar Studio

Desde un checkout con el código de Studio y del motor:

```sh
cd macOS/NXPortStudio
swift test
swift run NXPortStudio
```

Crear un paquete local:

```sh
./scripts/package_app.sh "/ruta/NX Port Studio.app"
```

El script no sobrescribe un destino existente. Su firma ad-hoc predeterminada corresponde a la **app de Studio para Mac**; una distribución pública notarizada es otro paso. Los **IPA de juegos se firman con Xcode**, sujetos a las reglas de cuenta, dispositivo y vencimiento de Apple.

### Crear un port

1. Abre **Entorno** y prepara las herramientas que el motor indique como necesarias.
2. En **Nuevo port**, selecciona la carpeta del juego y tu `prod.keys`.
3. Opcionalmente importa tus recursos originales en **Firmware** y selecciona el catálogo para nuevos ports.
4. Elige **Mac** o **iPhone/iPad**. En iOS, selecciona un dispositivo apto emparejado e introduce tu Team ID de Xcode.
5. Crea el port. En iOS, la operación sólo termina correctamente después de firmar y verificar el IPA. **Instalar al terminar** controla la instalación, no la firma.
6. Para renovar los ports del iPhone, abre **Dispositivos**. **Ports en este dispositivo** lista los ports instalados en el iPhone o iPad seleccionado. **Renovar** (o **Renovar todos**) vuelve a firmar e instalar cada uno desde el proyecto de Xcode con que Studio lo creó, antes de que caduque el perfil de 7 días de una cuenta de Apple gratuita. Las partidas guardadas se quedan en el dispositivo. Un port cuyo proyecto ya no está en el Mac hay que volver a crearlo. Así renové Super Mario Bros. Wonder en mi iPhone.

La interfaz inicia en español y permite elegir inglés, francés, japonés y chino simplificado en la pantalla **Entorno** o en el menú Idioma. El idioma de la interfaz y el del juego se configuran por separado. La salida técnica mantiene su idioma original. Los ports de Mac se instalan directamente en **Aplicaciones** y eliminan automáticamente el motor temporal, la extracción y los archivos de compilación. Las actualizaciones verifican la nueva app antes de reemplazar un port del mismo juego. Las partidas y los ajustes permanecen en Application Support. Los proyectos de iOS y sus archivos extraídos se conservan junto al juego para la firma con Xcode; las exportaciones IPA se guardan en Descargas de forma predeterminada.

## Cada modo de red tiene requisitos distintos

Los ports arrancan con los servicios de conexión automáticos. Elige En línea, Inalámbrico o LAN dentro del juego, sin seleccionar otro modo ni reiniciar. Configurar Nextendo es una acción independiente: la falta de credenciales online no bloquea el juego local. La desconexión y la dirección de descubrimiento opcional quedan como ajustes avanzados.

**LAN:** utiliza el modo LAN propio del juego y sockets IP reales. Requiere versiones coincidentes y la misma red. La carrera completada con Mario Kart 3.0.5 y la [creación de sala de un candidato anterior](dm/games/0100152000022000/README.md#local-network-validation) son resultados históricos. Ahora tengo un candidato privado 4.0.1 para Mac; todavía no he repetido con él la prueba física LAN/LDN.

**LDN:** transporta por IP el descubrimiento y los participantes del servicio inalámbrico local. Requiere un peer/módulo compatible y un juego coincidente. Las pruebas entre procesos no sustituyen una comprobación física.

Algunos juegos también necesitan una identidad del historial local al preparar la sala. Importa tu propio firmware en Studio y selecciónalo antes de crear el port. El importador puede extraer ese recurso privado de un módulo friends reconocido; validé recursos del firmware 23.0.1. [La implementación y sus límites](docs/reference/services.md#local-play-history-identity-required-after-network-creation) se documentan por separado de las cuentas online.

**Nextendo:** integra autorización de cuenta y políticas firmadas del servicio. Studio utiliza el ID de tu aplicación registrada y guarda las credenciales en el Llavero de esta Mac. OAuth con permisos de cuenta no se convierte automáticamente en una credencial NEX de juego. Una solicitud explícita puede obtener una credencial NEX verificada contra la identidad; ya comprobé ese paso de cuenta. Un servidor habilitado, una versión aceptada y una credencial guardada describen requisitos distintos; ninguno demuestra una partida online nativa. Consulta la política vigente en el catálogo firmado de la app. En la Mac, **Mantener Nextendo conectado**, en la página Nextendo de Studio, activa un pequeño agente en segundo plano. Con él, cada juego de Mac instalado usa una sola sesión sin pedir acceso al Llavero, y cerrar sesión llega a los juegos abiertos. Su panel **Amigos** muestra quién está en línea y me deja responder solicitudes de amistad, y puede avisar cuando un amigo se conecta. Lo probé solo con datos sintéticos, todavía no con un juego ([diseño y límites](docs/nextendo-agent.md)).

El port incluye **configuración de Nextendo desde el iPhone/iPad**: autorización en el navegador del sistema, cuenta en el Llavero de la app, actualización del catálogo firmado y comprobación de versión/servicios antes de iniciar. Cubrí el flujo con pruebas de datos sintéticos; sigo validando la autorización física en el navegador. Configurar la cuenta no confirma una partida nativa online.

En iOS, el runtime implementa el descubrimiento unicast automático en una subred IPv4 local apta y acotada cuando no dispone de broadcast/multicast. La dirección de peer avanzada es opcional. Comprobé la entrada a salas LAN en ambos roles con mi Switch física; aún no he validado una carrera completa en iPhone.

Para las salas creadas en el iPhone/iPad, Studio mantiene un [puente de descubrimiento local](dm/net/lan_relay.c) en el Mac mientras está abierto, en su ventana o solo en la barra de menús. Mantén Studio abierto en la misma red. El puente retransmite el descubrimiento LAN/LDN compatible; la partida conecta directamente a los participantes. Se inicia solo, vuelve a iniciarse si se detiene, muestra su estado y cualquier error (como el acceso a la red local denegado) en la pantalla **Entorno**, y no requiere cuenta ni introducir una IP. **El 31 de octubre probé Mario Kart 3.0.5 por LAN y LDN entre ports nativos Mac/iOS y mi Switch física, antes de sincronizar el motor. En iPhone comprobé la entrada a salas en ambos roles; aún no he validado allí una carrera completa.** Estos resultados no certifican todos los juegos, combinaciones de anfitrión ni el motor recién sincronizado.

### Bloqueos actuales de servicios de juego

En las pruebas TLS del 31 de octubre registré handshakes correctos con la CA del proveedor y fallos pendientes de hostname NEX y cadena de autenticación del dispositivo. Conservo esa evidencia y los errores de confianza no resueltos siguen fallando. Mi port privado actual de Mario Kart **4.0.1** en Mac completó [la carrera Mundial registrada arriba](dm/games/0100152000022000/README.md#nextendo-race-validation-2026-11-02); distingo esa ruta probada de las comprobaciones de confianza pendientes y los modos no probados. En Smash siguen abiertos Partida rápida y la estabilidad de sesiones posteriores. En Splatoon 2, dos conexiones TLS verificadas permitieron llegar al lobby y a la cola; dejé la partida para después y no doy por validado el juego entre pares. El [inventario de cobertura](docs/nextendo-coverage.md) separa los resultados reales de estos tres títulos de las 58 entradas del catálogo, 62 perfiles regionales y 22 planes de parches por build.

## Contenido del repositorio

Aquí mantengo código, arte original del proyecto, perfiles, herramientas, documentación y licencias de dependencias. No van juegos, datos de juego descifrados, claves, archivos de firmware, credenciales ni partidas personales. No se publican capturas, portadas, arte, iconos de juegos ni archivos originales del SDK de Nintendo. Los resultados de validación se describen en texto.

Consulta [Contributing](CONTRIBUTING.md) y la [hoja de ruta](ROADMAP.md). Este proyecto no está afiliado con Nintendo, Apple, Nextendo ni los autores del motor original; utilizar un motor o servicio no implica su respaldo.
