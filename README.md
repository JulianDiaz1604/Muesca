# Muesca

Isla dinamica para el notch del Mac: musica, avisos, actividades, clima, notificaciones y mas,
sobre el notch o en la barra de menu. Implementacion propia: no usa codigo, iconos ni nombres de otras apps.

> Version beta. Requiere macOS 14 o posterior.

## Instalacion

1. Descarga `Muesca-<version>.dmg` desde [Releases](https://github.com/JulianDiaz1604/Muesca/releases/latest).
2. Abre el DMG y arrastra **Muesca** a la carpeta **Aplicaciones**.
3. Abre Muesca desde Aplicaciones.

### La primera vez: "no se puede verificar el desarrollador"

Muesca no esta firmada con una cuenta de desarrollador de Apple, asi que macOS la bloquea la primera
vez que la abres, como a cualquier app de un desarrollador no identificado. Se permite una sola vez:

1. Abre Muesca. macOS dice que no se puede abrir; pulsa **OK** o **Listo**.
2. Ve a **Ajustes del Sistema > Privacidad y seguridad**.
3. Baja hasta **Seguridad**. Veras el mensaje "Se bloqueo el uso de Muesca". Pulsa **Abrir de todas formas**
   y confirma con tu contrasena o Touch ID.
4. En el aviso que aparece, pulsa **Abrir**.

Desde ahi abre normal. Si no aparece el boton, abre Muesca otra vez y vuelve a Privacidad y seguridad.

Tambien se puede desde la Terminal, quitando la marca de descarga:

    xattr -dr com.apple.quarantine /Applications/Muesca.app

### Permisos

Muesca pide cada permiso solo cuando enciendes la funcion que lo usa:

- **Accesibilidad**: reemplazar el aviso de volumen y brillo de macOS, leer notificaciones y contestar llamadas.
  En macOS 27 aparece en Privacidad y seguridad como "Device Control and Data Access". Si no responde,
  quita Muesca de la lista, reabrela y enciende su interruptor.
- **Automatizacion**: controlar Music y Spotify, y guardar una transcripcion en Notas.
- **Contactos**: solo para la foto de quien escribe en las notificaciones.
- **Calendarios**: solo para mostrar la proxima reunion. Se lee en la Mac y no se guarda.
- **Ubicacion**: solo para el clima con ubicacion precisa.
- **Grabacion de audio del sistema**: para las ondas con el sonido real y para transcribir llamadas. El audio no se guarda.

### Actualizaciones

Muesca busca versiones nuevas al abrirse y cada 6 horas. Si hay una, una ventana al frente muestra las
novedades; en una llamada o en pantalla completa avisa con una notificacion. Se instala con un clic y se vuelve a abrir sola, sin repetir el paso de "Abrir de todas formas" ni los permisos. Se apaga o se busca
a mano en **Ajustes > Actualizaciones**.

## Funciones

- Isla sobre el notch, o capsula dentro de la barra de menu en pantallas sin notch. Puede estar en todas las pantallas, en la integrada o en la principal.
- Recorrido inicial dentro de la isla, que ensena los gestos. Se repite desde Ajustes > General.
- Now Playing: caratula, ondas, controles y barra de avance, con Music, Spotify, los
  navegadores y cualquier app que informe lo que suena.
  Los videos del navegador muestran la miniatura ancha y saltos de 5 segundos.
- La isla abierta es de vidrio en macOS 26 o posterior, con el fondo desenfocado. Las dos cosas se pueden apagar,
  y el tinte del vidrio se gradua con una barra.
- Avisos de volumen, brillo, cargador, audifonos y cambio de salida de audio. Los audifonos giran en 3D, o usan
  un icono plano. Los modelos de terceros estan en [CREDITS.md](CREDITS.md).
- Avisos de concentracion y de modo de escucha de los AirPods. Se leen del registro de macOS,
  asi que hace falta una cuenta de administrador.
- Opcion para que la isla cerrada no muestre la actividad de la app que esta en primer plano. Viene apagada.
- Gestos con dos dedos y abrir con el mouse.
- Ajustes por secciones con buscador.
- Panel rapido en la barra de menu: cancion, fuente, salida de sonido, vidrio, actividades, bloqueo y ocultar la isla.
- Temporizadores de Reloj en un circulo al lado de la isla. Se leen de las preferencias de macOS.
- Actividad de Claude Code, Claude Desktop, Codex y Grok Build en la isla: tokens, tiempo, y aviso cuando espera una respuesta o termina. Se leen los registros que guardan en la Mac.
- Musica, asistente y temporizador se reparten entre la isla y sus costados. Se elige cual va en la isla, y deslizar
  dos dedos hacia un lado lleva la actividad de la isla a ese costado.
- Reproductor en la pantalla de bloqueo (experimental), con vidrio claro, escarchado o nativo.
- Con la Mac bloqueada (experimental): clima, baterias y concentracion debajo del reloj, la isla a la
  vista y la pantalla encendida un rato. Un clic en la caratula del reproductor la muestra grande,
  con su fondo desenfocado, a pantalla completa o con la letra, que se pinta letra por letra. La letra
  viene de [LRCLIB](https://lrclib.net), que recibe el titulo, el artista y la duracion de la cancion.
  Si el disco tiene caratula animada, se busca en las paginas publicas de Apple Music, que no son una
  API oficial y pueden cambiar; Apple recibe el titulo y el artista. Las dos se apagan en
  Ajustes > Bloqueo.
- Actualizaciones: busca al abrir y cada 6 horas, muestra las novedades en una ventana al frente y se instala con un clic, o sola si se activa en Ajustes > Actualizaciones. Cada version va firmada y se comprueba antes de instalarla.
- Portapapeles de archivos: se arrastran a la isla, quedan ahi mientras se cambia de app y se sacan arrastrando o se comparten.
  Se reordenan, se abren con Quick Look y se quitan sin tocar los originales. Tambien se ven y se manejan en Ajustes > Portapapeles.
- Proxima reunion: hora, titulo y enlace de la siguiente cita del calendario, con un boton para entrar. Desde 10 minutos antes
  avisa al costado de la isla. Viene apagada; se enciende en Ajustes > Calendario.
  Lee los calendarios de la app Calendario, sin modificarlos.
- Notificaciones de otras apps: el icono aparece a la izquierda de la isla. Un clic muestra el mensaje o abre la app.
- **Beta, apagada por defecto.** Llamadas de WhatsApp, FaceTime, el iPhone, Teams, Zoom, Discord, Slack, Webex, Telegram, Signal y Skype, y de Meet,
  Teams o Zoom en el navegador. La isla muestra la app, el tiempo y si la camara esta encendida, y la musica pasa a un
  costado. Abierta, silencia con el boton de la app o, si no lo encuentra, el microfono de la Mac.
  Una llamada en curso se reconoce porque la app usa el microfono, que Core Audio informa desde macOS 14 sin pedir
  permiso. Una llamada entrante se reconoce por el aviso de la app, si trae botones de aceptar y rechazar, y la isla
  los pulsa con el permiso de Accesibilidad. La isla abierta muestra los botones que ofrece cada app: silenciar,
  camara, compartir pantalla y colgar. La vista previa y la sala de espera no cuentan como llamada.
  Se enciende en Ajustes > Llamadas.
- **Experimental, apagado por defecto.** Transcribir una llamada: un boton en la pagina de la llamada la empieza y la detiene, y nunca
  empieza sola. Reconoce la voz en la Mac, separa lo que dices tu de lo que dicen los demas y no guarda el audio. El texto queda
  en el portapapeles 7 dias, o lo que elijas, y se exporta o se guarda en Notas. Avisa a los demas antes de empezar. Necesita macOS 26, y el
  idioma se descarga al elegirlo en Ajustes.
- Esquinas inferiores de la pantalla con notch redondeadas, si se activa en Ajustes > Comportamiento.
- Etiqueta de contenido explicito junto al titulo, segun el catalogo publico de Apple, que recibe el
  titulo y el artista. Se apaga en Ajustes > Música.
- Caratula animada en la isla abierta, si el disco la tiene. Usa la misma busqueda en Apple Music, se
  detiene al cerrar la isla y se apaga en Ajustes > Música.
- Clima, con la isla abierta y deslizando a un lado. El pronostico es de
  [Open-Meteo](https://open-meteo.com) (CC BY 4.0, gratis solo para uso no comercial), que recibe la
  ubicacion redondeada a un kilometro. Sin ubicacion precisa, la ciudad se estima por la IP con
  [country.is](https://country.is).

## Compilar desde el codigo

Requiere macOS 14 o superior y Xcode (o Command Line Tools).

    ./build.sh          # compila, instala en ~/Applications/Muesca.app y la abre
    ./test.sh           # pruebas
    Tools/make-dmg.sh   # arma el instalador en build/

`build.sh` firma con el certificado "Muesca Local" del llavero si existe, y asi macOS conserva los
permisos al recompilar. Si no existe, firma ad hoc y hay que dar Accesibilidad otra vez despues de cada compilacion.

Para ver que esta detectando la app mientras la usas:

    log stream --predicate 'subsystem == "local.muesca.app"'

Las ramas y la forma de publicar versiones estan en [CONTRIBUTING.md](CONTRIBUTING.md).

## Lo que falta

- Conexion con el iPhone.
- Letras y ecualizador.

## APIs privadas

Brillo (DisplayServices), pantalla de bloqueo (SkyLight) y el audio de otras apps
(MediaRemote) usan APIs privadas de Apple. Tambien el desenfoque detras del panel rapido.
Sirven para uso personal; no pasan la revision de la App Store.
