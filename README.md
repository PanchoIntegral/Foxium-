# Foxium

CAD mecánico local para macOS en Apple Silicon. SwiftUI y MetalKit presentan el modelo. Open CASCADE construye y valida los sólidos en C++20 mediante una API C. Las operaciones y los documentos manuales funcionan sin conexión.

[Guía de desarrollo con varios agentes](README-AGENTES.md) · Encargos, dependencias, pruebas y orden de integración.

## Estado del desarrollo

**Foxium ya guarda y recupera la placa de prueba, y el cliente MCP de Codex puede solicitar y descartar una propuesta.** Las pruebas automáticas recorren el flujo manual en el modelo de la app. Bambu Studio laminó el STL exportado. Quedan por verificar los controles de la interfaz, la impresión física y el recorrido completo desde una petición en español hasta la aprobación local.

La numeración sigue el plan de implementación de Foxium, que adelantó la placa imprimible a la fase 2.

| Fase | Ya está implementado | Qué falta para cerrar |
| --- | --- | --- |
| **0. Motor y entorno** | C++20 y OCCT en ARM64, adaptador C, pruebas del motor, intercambio STEP/STL y prueba MCP por stdio. | Criterio técnico de esta fase verificado en el Mac de desarrollo. |
| **1. App nativa y visor 3D** | SwiftUI, visor Metal, caja y cilindro, órbita, zoom, desplazamiento, vistas ortogonales, ajuste, cuadrícula y ejes. | Probar interacción real con mouse y trackpad, Retina y rendimiento del visor. Se verificó la inicialización del pipeline Metal. |
| **2. Perforaciones y primera pieza** | Resta de sólidos, perforaciones, selección de cuerpos y caras, medición y STL. Se verificó el cierre del STL de 60 × 40 × 10 mm y se laminó en Bambu Studio. | Repetir el flujo desde la interfaz e imprimir la placa de prueba en la Bambu Lab A1. |
| **3. Documentos e historial** | Formato `.foxium` versionado, regeneración de operaciones, guardado atómico y deshacer/rehacer. El B-Rep de los sólidos importados queda incorporado al documento. | Validar los diálogos de guardado y apertura. Las pruebas ya cubren archivos dañados, versiones incompatibles y errores de escritura. La regeneración actual evalúa el historial completo. |
| **4. Bocetos y extrusión** | Rectángulos y círculos en XY, XZ y YZ, edición numérica, colocación con clic, ajuste a rejilla y previsualización de extrusión. | Verificar visualmente la colocación, la edición y la previsualización en los tres planos. Las pruebas comprueban posición, dimensiones, volumen y descarte de la vista previa para ambos perfiles en cada plano. |
| **5. Intercambio y MVP manual** | Importación STEP de un sólido, exportación STEP/STL y ZIP ARM64 con bibliotecas incluidas y firma local. | Probar el paquete en otro Mac ARM64 sin Homebrew y revisar el visor y los bocetos con VoiceOver. Revisar licencias y notarización antes de una distribución general. |
| **6. Transacciones para MCP** | Planes tipados, borradores aislados, aprobación local, aplicación como un lote, deshacer por lote, revisión e idempotencia. | Verificar el selector nativo. Las pruebas ya cubren cancelación, rechazo de solicitudes simultáneas, errores de escritura y reintentos. |
| **7. Servidor MCP local** | Helper con el SDK Swift fijado, stdio y socket Unix privado. Tras desconectar el cliente simulado, Codex consultó la misma sesión, pidió una vista previa y la descartó. | Probar una desconexión durante una operación y la recuperación del cliente. |
| **8. Codex y autorización** | Autorización por documento, sesión revocable, expiración, límites y aprobación en Foxium. | Verificar la aprobación desde la interfaz. Se probaron caducidad de propuesta y sesión con reloj simulado, revocación, rechazo de otro documento y renovación. |
| **9. Diseño en español** | Herramientas para proponer operaciones, editar parámetros y solicitar exportación. El plan tipado de la placa de cuatro agujeros tiene cobertura automática. | Pedir la pieza desde Codex en español y comprobar que pide aclaraciones cuando faltan medidas. Repetir el flujo de edición y exportación con aprobación local. |
| **10. Validación y MVP asistido** | Medición y validez B-Rep, cierre de la malla visual y comparación de la envolvente con el volumen de impresión configurado. | Evaluar prompts en español, repetir regresiones tras fallos de sesión y verificar el paquete completo. El análisis actual cubre cierre y dimensiones en la orientación elegida. |
| **11. Visor y navegación** | Manipulador XYZ, cubo de orientación, seis vistas ortogonales, aristas, resaltado de caras, cotas, acabados y paneles ocultables. | Revisar la interacción y el rendimiento con modelos grandes en pantalla Retina. |
| **12. Modelado con varios cuerpos** | Selección múltiple, desplazamiento, giro, copias, unión, resta e intersección con vista previa e historial. | Validar los controles en macOS y probar piezas importadas complejas. |
| **13. Redondeos, chaflanes y vaciado** | Selección de aristas, contorno de cara o cuerpo completo, chaflán simétrico y vaciado hacia dentro con una abertura. Vista previa, historial y MCP. | Revisar la selección en geometrías complejas y comprobar las tolerancias en piezas impresas. |
| **14 y 14.1. Bocetos** | Perfiles sobre planos principales y caras planas, elipses, arcos, polígonos regulares, ranuras, hasta 32 huecos circulares, cotas de cuerda y dirección, reglas horizontal, vertical y rígida. | Ver 14.2. |
| **14.2. Bocetos paramétricos** | Relaciones entre cuerdas, tangencia consecutiva, recorte de esquinas, extensión de rectas y trayectorias abiertas. | Contornos interiores arbitrarios y resolución general de restricciones simultáneas. |
| **15. Patrones y simetría** | Patrones rectangulares y circulares de perforaciones, copia reflejada en planos principales desplazables. | Repetir cuerpos y otras operaciones. |
| **16. Modelado avanzado** | Revolución, extrusión en ambos sentidos y corte o relieve en caras planas. | Ver 16.1. |
| **16.1. Formas avanzadas** | Barrido circular por una trayectoria plana, transición entre dos perfiles, extrusión directa de caras y roscas helicoidales en componentes. | Barrido de sección libre, más secciones de transición, roscas sobre caras existentes y desmoldeo. |
| **17. Mecánica** | Diámetros editables de paso libre M3, M4, M5, M6, M8 y M10. Avellanado de 90° desde el extremo positivo. | Ver 17.1. |
| **17.1. Componentes** | Engranajes rectos, rodamientos de bolas, tornillos hexagonales, varillas, tuercas y arandelas. | Validación física de ajustes y jaulas de rodamientos. |
| **18. Montaje** | Alineación por eje, articulaciones de giro y deslizamiento con límites y medición de interferencias. | Ver 18.1. |
| **18.1. Simulación** | Trenes planos de engranajes externos, rodamientos, giros y deslizamientos en Metal. | Dinámica de contacto, fuerzas, ejes inclinados y acoplamiento de ruedas solidarias en un mismo eje. |
| **19 y 19.1. Planos técnicos** | Tres proyecciones, líneas ocultas, cotas exteriores con tolerancia simétrica, diámetro seleccionable en planta, sección XZ desplazable, PDF A0 a A4 y DXF de una vista. | Cotas asociativas, tolerancias individuales y geométricas, ejes, detalles ampliados y cortes en otros planos. Validar el intercambio en CAD/CAM externo. |
| **20. Asistente local** | Apple Intelligence propone una caja, cilindro o perforación pasante XY. Previsualización y aprobación en el inspector. | Edición general, conversación, imágenes y solicitudes con varias operaciones. |
| **21. Restricciones** | Puntos fijos, longitudes fijas combinables con reglas de dirección e igualdad de cuerdas con referencia editable. Grados de libertad locales en perfiles rectos y detección de reglas dependientes o incompatibles, con los segmentos implicados. | Solución simultánea general, ecuaciones y splines. Incluir arcos y reglas relativas en el recuento. Probar el panel a mano. |
| **22. Componentes** | Inventario de cuerpos visibles con material y masa, exportación CSV por instancia y vista explosionada que no altera el documento. | Agrupar por referencia de pieza, subensamblajes y colisiones dinámicas. Probar a mano la vista explosionada. |
| **23. Chapa** | Uno o dos pliegues de 1° a 179°, cada uno con sentido, radio y factor K. Rechazo de tramos que se tocan o se cruzan. Desarrollo y perímetro de corte DXF. | Más de dos pliegues, alivios, marcas de pliegue en el DXF y desarrollo tras operaciones posteriores. Abrir el DXF en un lector externo. |
| **24. Superficies** | Vista previa de una superficie B-spline con pesos iguales sobre una red de 2 a 16 puntos por lado, con alturas editables. | Pesos y separación editables, y guardar la superficie o convertirla en sólido. |
| **25. Análisis** | Material por pieza con densidad y módulo de Young, masa, centro de masa y tracción axial. Barras 1D por elementos finitos con apoyos, cargas nodales, reacciones y referencia analítica. | Mallado y análisis 3D, sección variable y apoyos intermedios. |
| **26. CAM** | Simulación local del fresado exterior del desarrollo de una chapa: aproximación, bajada, corte y retirada. | Contornos cóncavos, varias pasadas, posprocesador de máquina y validación física. |

### Orden del trabajo pendiente

1. **Cerrar el flujo manual.** Desde el ZIP, crear un rectángulo de 60 × 40 mm, extruirlo 10 mm y perforar Ø8 mm. Editar el ancho, deshacer, rehacer, guardar y reabrir. Exportar ambos formatos, reimportar el STEP y comprobar las medidas.
2. **Validar impresión y distribución local.** Confirmar el perfil de la A1, imprimir una pieza de prueba no crítica y comprobar el ZIP en otro Mac ARM64 sin herramientas de desarrollo.
3. **Cerrar el flujo de Codex.** Pedir la placa de 80 × 50 × 10 mm con cuatro perforaciones Ø6 mm, verificar la vista previa y aprobar en Foxium. Repetir con un cambio de espesor, una exportación y una solicitud ambigua. Ejecutar también los casos de cancelación, revisión obsoleta y sesión revocada.

## Plano técnico de un cuerpo

Selecciona un solo cuerpo del historial y abre **Exportar → Plano técnico 2D · PDF y DXF…**. La hoja muestra planta, alzado y perfil derecho en tercer diedro. Para la sección A–A, escribe la coordenada Y absoluta en mm y pulsa **Actualizar**. La línea en planta marca el corte XZ y el rayado representa el material intersectado. Desactiva la sección si el plano pasa por un espacio vacío.

**Cotas exteriores ±** aplica la misma tolerancia simétrica en mm a las tres dimensiones exteriores del PDF. Déjalo vacío para omitirla. En **Diámetro en planta**, selecciona un círculo visible por diámetro y coordenadas X/Y para añadir su centro y una cota Ø con directriz. La tolerancia exterior no se aplica al diámetro. Revisa la legibilidad en piezas con aristas muy próximas.

**Guardar PDF** conserva la hoja horizontal del formato elegido en **Hoja** (A4 a A0) de la vista previa con escala automática y cotas exteriores. Imprime al 100 %. **Guardar DXF** exporta la vista elegida en coordenadas del modelo, en mm a escala 1:1. Incluye solo aristas visibles o el contorno de la sección. Los círculos completos visibles que el motor reconoce en las tres proyecciones se exportan como CIRCLE. Las demás curvas y las secciones se aproximan mediante segmentos LINE con deflexión objetivo de 0,01 mm. Una proyección puede incluir aristas interiores. Revisa los contornos y tolerancias antes de mecanizar.

El plano corresponde al cuerpo al abrir el diálogo. Vuelve a generarlo después de editar la pieza. El documento .foxium no guarda la hoja ni la posición del corte, la tolerancia o el diámetro elegido.

## Bocetos, chapa y análisis

- En un perfil libre o trayectoria, **Fijar punto** bloquea las coordenadas del vértice marcado en rojo. **Fijar longitud** conserva la distancia al siguiente punto y se combina con reglas como horizontal o perpendicular. Edita **Cuerda (mm)** para cambiar esa distancia. Libera la longitud antes de igualarla a otra. Los ajustes se guardan con el boceto. El cálculo iterativo puede no converger en ciclos complejos. En tal caso se descarta el cambio.
- El panel **Restricciones** del mismo editor muestra los grados de libertad y los segmentos con reglas dependientes o incompatibles. El diagnóstico es local y puede variar con tramos alineados. Rígido, paralelo, perpendicular, tangente e igual cuerda quedan fuera del recuento, y de los arcos solo cuenta la cuerda. Si hay alguno, se indica «Cálculo parcial» y el número es un máximo.
- En un perfil libre, selecciona un segmento, elige **Regla → Igual cuerda** y ajusta **Referencia**. Edita la longitud del segmento de referencia. En un arco se iguala la distancia entre extremos.
- En **Crear → Chapa plegada**, introduce los dos tramos rectos medidos hasta las tangencias, ancho, espesor, radio interior, giro desde la chapa plana (1° a 179°) y factor K. Los documentos sin ángulo usan 90°. El desarrollo suma los tramos y el giro en radianes × (radio + K × espesor), según la [fórmula de factor K](https://help.solidworks.com/2015/English/SolidWorks/sldworks/c_K_Factor.htm). Calibra K con la herramienta y el material reales. Aplica y selecciona el cuerpo de chapa para **Exportar → Desarrollo de chapa · DXF de corte**. Solo se incluye el perímetro, sin marcar los pliegues.
- Activa **Segundo pliegue** para añadir el tramo C con su propio giro, sentido, radio interior y factor K. Dos giros en el mismo sentido forman una U y en sentidos opuestos una Z. El inspector muestra los centros de pliegue medidos desde A. Con tramos de 40, 20 y 30 mm, dos giros de 90°, radio de 3 mm, espesor de 2 mm y K de 0,4, el desarrollo mide 101,9381 mm.
- Con la chapa seleccionada, **Exportar → Simular fresado exterior del desarrollo…** dibuja el recorrido del centro de la fresa. Ajusta diámetro, profundidad, avance y altura de retirada. Los valores iniciales son ejemplos, no recomendaciones de corte. No genera código de máquina ni sustituye la validación física.
- **Material físico**, en el inspector del cuerpo seleccionado, asigna nombre, densidad en g/cm³ y módulo de Young opcional en GPa. Es independiente de **Acabado**. Las copias y las operaciones posteriores heredan el material mientras no tengan uno propio. La unión de dos piezas con materiales distintos queda sin material.
- **Vista → Lista de componentes y masa** muestra una fila por cuerpo visible, la masa total y el centro de masa, y exporta el inventario CSV. El nombre corresponde a la última operación. Las piezas sin material usan la densidad uniforme del diálogo y se marcan con ≈ como estimación. El valor inicial de 7,85 g/cm³ es un ejemplo y no se guarda.
- **Vista → Análisis del cuerpo seleccionado** calcula la masa, el centro de volumen y el centro de masa. En cajas y cilindros sin modificar también estima [tracción axial](https://eng.libretexts.org/Bookshelves/Mechanical_Engineering/Strength_of_Materials/05%3A_Axial_Loading) uniforme en Z con tensión F/A y alargamiento FL/(EA). Usa N, mm y módulo en GPa. Solo aplica a pequeñas deformaciones elásticas. No verifica resistencia, uniones ni seguridad de la pieza.
- **Vista → Análisis de barra 1D…** divide una barra recta en elementos axiales y compara desplazamientos, tensiones y reacciones con la solución analítica. Requiere un material con módulo de Young y al menos un extremo fijo. Cada carga debe caer en un nodo. La longitud y el área se rellenan en cajas y cilindros sin modificar. En las demás piezas las introduces tú. No es un cálculo 3D de la pieza.
- **Vista → Vista explosionada…** separa los cuerpos visibles entre 0 y 300 %. **Restablecer** los devuelve a su posición. Solo cambia la presentación.
- **Boceto → Superficie NURBS (vista previa)…** dibuja una superficie abierta a partir de las alturas de una red de puntos. No tiene volumen ni masa, no se exporta y no se añade al documento.

## Abrir o compilar

Descomprime `build/Foxium-arm64.zip` en una carpeta local sin sincronización y abre `Foxium.app`. El paquete de desarrollo lleva sus bibliotecas dinámicas y una firma local ad hoc. El mínimo de esta compilación es macOS 27.0, que coincide con el binario de OCCT usado.

Para compilar se requiere Xcode, Homebrew y Python 3. La configuración verificada usa Xcode 27.0, Swift 6.4, CMake 4.5.2 y OCCT 8.0.2.

```sh
brew install cmake opencascade
swift build --package-path mcp --scratch-path build/mcp
scripts/build-app.sh --test
```

El paso de Swift Package Manager habilita MCP. Puedes omitirlo en una compilación limpia del CAD manual. La aplicación queda en `build/Foxium.app` y el ZIP en `build/Foxium-arm64.zip`.

### IntelliSense en VS Code

Abre la carpeta raíz de Foxium. CMake genera `build/engine/compile_commands.json` con los argumentos de C++20 y las rutas de Open CASCADE. La extensión C/C++ lee esa base mediante `.vscode/settings.json`. Si el panel Problemas conserva diagnósticos C/C++(1696) antiguos tras compilar, usa **C/C++: Reset IntelliSense Database** desde la paleta de comandos.

## Crear la primera pieza

1. En **Crear**, elige **Caja** y aplica las medidas 60 × 40 × 10 mm.
2. Con el cuerpo seleccionado, elige **Perforar**. Aplica Ø8 mm en XY con centro U30, V20.
3. Comprueba el volumen de 23 497.35 mm³. Usa arrastre para orbitar, Mayúsculas + arrastre para desplazar y la rueda o el gesto de pellizco para ampliar.
4. Puedes editar una operación desde **Historial**. Un cambio inválido conserva el modelo anterior.
5. Guarda como `.foxium` o exporta el cuerpo seleccionado a STEP o STL. Usa milímetros al importar el STL en el laminador.

Para repetirlo con boceto, crea un **Rectángulo** o **Círculo**. Define el plano y las dimensiones. Puedes colocar la esquina del rectángulo o el centro del círculo con un clic en la cuadrícula. Desactiva **Ajustar a la cuadrícula** para colocar el punto libremente o escribe sus coordenadas exactas en el inspector. Aplica el boceto y elige **Extruir → Previsualizar** para comprobar el resultado antes de aplicarlo. Usa **Vista → Cuadrícula y ejes** para controlar la referencia 3D.

Abrir y guardar utiliza un documento JSON versionado, con B-Rep incorporado para sólidos importados. El historial se regenera desde el documento al abrirlo.

## Dibujar y extruir un perfil libre

1. Abre **Boceto → Perfil libre** y elige XY, XZ o YZ. Haz clic para añadir entre 3 y 128 vértices. El último se conecta al primero automáticamente. Deja el primer punto sin repetir.
2. Arrastra un vértice o selecciónalo en **Punto** y ajusta sus coordenadas U y V en milímetros. **Rejilla** controla el ajuste al dibujar. **Cotas** muestra la longitud de los lados que tienen espacio para una etiqueta.
3. Cada punto controla el segmento que sale de él. Cambia **Cuerda** para ajustar la distancia entre extremos y **Regla** para dejarlo libre, horizontal, vertical o rígido. Al arrastrar, un segmento rígido conserva su longitud y dirección. **Deshacer** en el editor revierte el último cambio local.
4. Pulsa **Aplicar boceto** y luego **Extruir → Previsualizar**. Para modificar la pieza vuelve a **Historial → Perfil libre → Editar boceto**. Al aplicar, Foxium regenera las operaciones siguientes. Los segmentos cruzados, puntos coincidentes y perfiles sin área se rechazan.

Para probar, dibuja una L con los pares U y V `(0,0), (60,0), (60,10), (20,10), (20,40), (0,40)`. Con 5 mm de extrusión el volumen es de 6 000 mm³. Por MCP, `create_polygon` recibe `plane` y `pointsMm` como lista de pares y se puede enlazar con `extrude` mediante `resultRef`.

### Bocetos en caras y herramientas mecánicas

* En una caja de 60 × 40 × 10 mm selecciona la cara superior y abre **Boceto → Sobre cara seleccionada → Plantilla → Ranura**. La zona gris representa la cara. U y V parten del centro de área de la cara, que puede quedar fuera de una superficie cóncava. Pulsa **Aplicar boceto → Extruir → Cortar**, introduce 3 mm y previsualiza. **Añadir** genera un relieve hacia fuera. Al editar la base comprueba la vista previa, ya que una operación que cambie la numeración de caras puede alterar el soporte.
* **Plantilla** está disponible al empezar un perfil vacío. **Dirección** orienta la cuerda respecto a U y la deja rígida. **Arco** admite de −180° a 180°. El valor cero traza una recta. **Añadir hueco** permite hasta 32 aberturas circulares separadas, completamente interiores.
* Para una revolución, dibuja un perfil libre a la derecha del eje V en un plano principal. Selecciónalo y usa **Boceto → Revolución alrededor de V**. Para extruirlo, **Extruir → Ambos sentidos** permite dos distancias independientes.
* **Transformar → Simetría** conserva el cuerpo original. **Transformar → Patrón de agujeros y avellanado** distribuye hasta 64 centros alrededor de U y V. El patrón circular recorre una vuelta completa. Para un solo avellanado usa una columna y una fila. Revisa holguras y profundidad según la tornillería elegida. El avellanado toma la cota máxima del cuerpo, por lo que requiere una cara plana en ese extremo.
* **Asistente** usa el modelo local de Apple Intelligence cuando está disponible. Prueba «Crea una caja de 60 mm de ancho, 40 mm de largo y 10 mm de altura». Comprueba las medidas generadas y pulsa **Aplicar** o **Cancelar**. La prueba opcional del modelo se activa con `FOXIUM_TEST_AI=1 scripts/build-app.sh --test`.

**Compatibilidad.** Foxium abre documentos v1, v2, v3 y v4. Al guardar escribe v4, que añade el material físico y el segundo pliegue. Las versiones anteriores rechazan los documentos v4. Conserva una copia del original si necesitas abrirlo con la aplicación anterior.

### Operaciones avanzadas

* En **Perfil libre → Regla**, elige **Paralelo** o **Perpendicular** y selecciona la cuerda de referencia. **Tangente** usa la salida del segmento anterior. Una relación ajusta el punto final y mantiene la longitud actual de la cuerda. Si surgen conflictos, libera una regla. **Recortar** sustituye una esquina por un tramo recto y **Extender** prolonga los vecinos del tramo elegido hasta su intersección.
* En **Boceto → Trayectoria abierta**, marca dos o más puntos. Aplica y elige **Boceto → Barrido circular · Sweep**. Los arcos se definen por su ángulo. En un perfil cerrado se omite el último tramo de cierre.
* Crea dos bocetos en el mismo plano, por ejemplo círculos de radios 10 y 5. Selecciona el primero en el historial y usa **Boceto → Transición · Loft** para elegir el segundo. Define la distancia normal al plano. Admite rectángulos, círculos y perfiles libres sin huecos.
* Haz clic derecho en una cara para abrir sus operaciones. Sobre una cara plana, arrastra verticalmente con **⇧⌥**. Al soltar se previsualiza la extrusión. Arriba añade material y abajo corta. Revisa la distancia en el inspector antes de aplicar. El arrastre derecho desplaza la vista.
* En **Crear → Componentes mecánicos**, selecciona la pieza y la métrica. La rosca derecha se modela mediante un corte helicoidal de 60° con crestas y fondos planos. Admite entre 1 y 80 vueltas. La tuerca usa 0,1 mm de holgura radial. Son modelos de referencia, sin certificación dimensional o de carga. Prueba el ajuste antes de usarlos. Para comprobar las seis métricas al compilar usa `FOXIUM_TEST_METRICS=1 scripts/build-app.sh --test`.
* Selecciona la base y después otro cuerpo con **⌘ + clic**. En **Combinar → Ensamblar por eje**, el segundo se centra en el extremo positivo de la caja envolvente del primero. Ajusta la separación, previsualiza y aplica. Para medir el volumen compartido vuelve a seleccionar ambos cuerpos y elige **Combinar → Comprobar interferencia**.

### Manipulador XYZ, engranajes y articulaciones

1. **Mover una pieza.** Selecciona un cuerpo y arrastra la flecha roja X, verde Y o azul Z. Mantén ⇧ para ajustar a milímetros enteros o usa Esc durante el arrastre para descartarlo. Al soltar, revisa la vista previa y pulsa **Aplicar** o **Cancelar**. Los ejes que apuntan a la cámara se ocultan. Gira la vista para acceder a ellos. Puedes ocultar las flechas en **Vista → Manipulador XYZ**.
2. **Crear un engranaje.** Abre **Crear → Componentes mecánicos → Engranaje recto**. Admite de 18 a 120 dientes, módulo de 0,2 a 10 mm, espesor y diámetro de agujero (0 para un centro macizo). Los flancos aproximan la evolvente por interpolación con un ángulo de presión de 20°. El pie usa una unión radial al círculo de fondo cuando queda por debajo del círculo base. No se modelan redondeos de fabricación ni juego entre dientes. El diámetro primitivo es el módulo multiplicado por los dientes. Para dos ruedas del mismo módulo la separación nominal entre centros es la mitad de la suma de sus diámetros primitivos.
3. **Articular dos cuerpos.** Selecciona el fijo y luego, con ⌘ + clic, el móvil. Elige **Combinar → Articulación → Giro** o **Deslizamiento**. Selecciona X, Y o Z. El giro admite un pivote desplazado en mm respecto al centro de la caja envolvente del fijo. El deslizamiento parte de la posición inicial del móvil. Configura los límites y la posición en grados o milímetros. Previsualiza y aplica. Vuelve a la operación en el historial para cambiar la posición. El eje se expresa en coordenadas globales y sigue el desplazamiento del centro de la referencia al regenerar.
4. **Revisar el montaje.** La reproducción no detiene el movimiento al colisionar. Usa **Combinar → Comprobar interferencia** para revisar una posición. Los documentos con engranajes o articulaciones requieren esta compilación o una posterior.

### Probar una transmisión

Abre **Archivo → Abrir ejemplo de transmisión**. La app carga una copia sin título de `examples/Transmision.foxium`. En el inspector o en **Vista**, elige **Simular mecanismo → Reproducir**. Con 12 RPM de entrada, las ruedas de 20, 40 y 24 dientes giran a 12, −6 y 10 RPM. El signo indica el sentido. La órbita de las bolas del rodamiento de ejemplo es de 4,4 RPM.

* **Acoplar.** Crea dos engranajes del mismo módulo. En Historial selecciona la motriz y añade la conducida con ⌘ + clic. Abre **Combinar → Acoplar engranajes**. Define la orientación de la línea entre centros en XY (0° hacia +X, 90° hacia +Y). Al previsualizar, Foxium alinea las bases y calcula la separación y la fase de los dientes. Aplica y usa la salida como motriz de la siguiente etapa. La velocidad de salida es la velocidad de entrada multiplicada por −Z₁/Z₂. Modifica las operaciones de origen para cambiar los dientes o mover el tren. Mantén los ejes paralelos a Z.
* **Rodamiento.** En **Crear → Componentes mecánicos → Rodamiento de bolas**, ajusta los diámetros, ancho y número de bolas. Es un componente compuesto de dos aros ranurados y esferas sin jaula. Se exporta completo en STEP o STL. El importador STEP de Foxium sigue limitado a un único sólido. La animación muestra la órbita ideal de las bolas con el aro exterior fijo, sin resolver su giro individual. Los rodamientos independientes toman las RPM de entrada.
* **Reproducción.** Ajusta la entrada entre 1 y 120 RPM, pausa, invierte o reinicia. Las articulaciones oscilan entre sus límites con un ciclo por vuelta. Cerrar el simulador conserva el documento y su historial. La exportación utiliza la geometría aplicada, no el fotograma animado. No se calculan rozamiento, cargas ni colisiones continuas.

## Trabajar con varios cuerpos

1. Crea una caja de 60 × 40 × 10 mm. Elige **Transformar → Duplicar** y escribe 30 mm en X, con Y, Z y giro a cero. Usa **Previsualizar** y después **Aplicar**.
2. Haz clic en el primer cuerpo y usa **⌘ + clic** en el segundo, en el visor o en **Historial**. Los números del historial identifican los cuerpos visibles. En una resta, el primero es la base.
3. Elige **Combinar → Unir**. Comprueba que el resultado mide 90 × 40 × 10 mm y tiene 36 000 mm³. Deshaz con **⌘Z** y prueba **Intersección**. La zona común tiene 12 000 mm³. Si el resultado queda vacío o contiene varios sólidos, Foxium conserva el modelo previo.
4. Para mover varios cuerpos juntos, selecciónalos y usa **Transformar → Mover y girar**. Cada cuerpo gira sobre su propio centro de envolvente alrededor del eje global elegido y después se desplaza en milímetros. Un solo **⌘Z** revierte todo el lote.

Pulsa una cara del cubo para alinear la cámara. En **Vista** puedes ajustar el encuadre, alternar las aristas y las cotas del cuerpo seleccionado u ocultar los paneles. Las cotas corresponden a la envolvente en los ejes globales. Las dimensiones proyectadas demasiado cortas se consultan en **Mediciones**. **Acabado** cambia el aspecto visual en el documento, sin modificar la geometría ni asignar propiedades físicas.

## Redondear, achaflanar y vaciar

En **Detalles** (icono de cubo transparente) puedes modificar un cuerpo a la vez. El inspector muestra el alcance de la operación antes de aplicarla.

- **Una arista**. Mantén ⌥ y haz clic dentro de la pieza, muy cerca del borde. Comprueba el número de arista en el inspector. Elige **Redondear** para definir el radio o **Chaflán** para definir la distancia simétrica.
- **Contorno de una cara**. Haz clic en la cara y elige la operación en la sección de contorno. Incluye los bordes de los orificios de esa cara. Open CASCADE puede prolongar la operación por aristas tangentes.
- **Cuerpo completo**. Usa **Redondear todas** o **Chaflán en todas**. Si la medida es demasiado grande, prueba una menor o limita la selección.
- **Vaciado**. Selecciona la cara que quieres retirar y elige **Vaciar por la cara seleccionada**. Introduce el espesor de pared en mm. En una caja de 60 × 40 × 10 mm, abrir la cara superior con 2 mm de espesor deja una cavidad de 56 × 36 × 8 mm y un volumen de material de 7 872 mm³.

Usa **Previsualizar** y **Aplicar**. Puedes cambiar la medida desde **Historial** o deshacer con ⌘Z. Si una operación falla, se conserva el modelo anterior. Las caras y aristas se guardan por número dentro del cuerpo de entrada. Al editar operaciones anteriores que alteran su topología, revisa que el detalle siga sobre la cara o arista deseada.

## Conectar un cliente MCP

En Foxium usa **MCP → Autorizar documento actual** y **Copiar variables de conexión**. Las variables contienen las credenciales de una sesión local. Pásalas al entorno del helper `Foxium.app/Contents/Helpers/foxium-mcp-server` en tu cliente stdio. Por ejemplo, en una sesión de terminal privada, exporta `FOXIUM_SOCKET` y `FOXIUM_TOKEN` con los valores copiados y registra el helper con Codex mediante `env_vars`:

```toml
[mcp_servers.foxium]
command = "/ruta/absoluta/Foxium.app/Contents/Helpers/foxium-mcp-server"
env_vars = ["FOXIUM_SOCKET", "FOXIUM_TOKEN"]
```

La sesión autoriza el documento activo durante un máximo de 30 minutos y 20 llamadas. Cambiar de documento o usar **Revocar sesión** invalida el acceso. Cada propuesta puede incluir hasta 15 operaciones y caduca a los dos minutos. Foxium muestra la previsualización y pide aprobación en la app. Para exportar, Foxium indica el número de cuerpo y el formato, abre el selector de destino y vuelve a comprobar la autorización al cerrarlo. La selección del editor se conserva.

Con un cliente conectado, prueba «Crea una placa de 80 × 50 × 10 mm con cuatro agujeros pasantes Ø6 mm, con los centros a 10 mm de los bordes». El volumen esperado es 38 869.03 mm³. La prueba con Codex usa las operaciones de `tests/plate.json`. También admite `transform`, con desplazamientos `dxMm`, `dyMm`, `dzMm`, eje `axis` (X, Y o Z), giro `degrees` y opción `copy`. Las operaciones `union`, `intersect` y `subtract` reciben `target` y `tool`.

Para los detalles, consulta `get_document_summary` después de seleccionar en Foxium. Usa `selectedBodyId` como `target`. En `fillet` (`radiusMm`) y `chamfer` (`distanceMm`) indica solo uno entre `edgeNumber`, `faceNumber` o `allEdges: true`. En `shell` indica `faceNumber` y `thicknessMm`. Los números empiezan en 1.

## Verificación

Para probar solo el motor C++ sin compilar la app, ejecuta desde la raíz del proyecto

```sh
cmake -S engine -B build/engine -DCMAKE_PREFIX_PATH="$(brew --prefix opencascade)" -DBUILD_TESTING=ON
cmake --build build/engine --parallel
ctest --test-dir build/engine --output-on-failure
```

La prueba `engine-unit` comprueba los límites de entrada y el manejo de errores de la API C. La prueba `engine` combina operaciones geométricas, selección de caras y aristas desde la malla e intercambio de archivos.

`scripts/build-app.sh --test` comprueba medidas analíticas, extrusiones en los tres planos, entradas inválidas, ida y vuelta STEP/B-Rep, persistencia del modelo, historial y las propuestas MCP. Si el helper está compilado, también verifica la negociación MCP, el catálogo y una consulta a través del socket Unix.

Las pruebas generan y verifican los archivos STL, STEP y B-Rep en una carpeta temporal que se borra al salir. Para conservar una placa de referencia, ejecuta explícitamente este comando después de compilar.

```sh
build/engine/foxium-check build/reference
```

Ese comando deja los tres formatos en `build/reference`.

Para incluir el cliente MCP de Codex, compila primero el helper y ejecuta lo siguiente con `codex` en el PATH.

```sh
FOXIUM_TEST_CODEX=1 scripts/build-app.sh --test
```

La prueba inicia `codex app-server` con una configuración temporal y un hilo efímero. Se verificó con Codex CLI 0.179.0-alpha.5.1 y 0.180.0-alpha.5. Consulta la revisión, solicita la placa de cuatro agujeros, comprueba el volumen y descarta la propuesta. No envía un prompt a un modelo. Las pruebas Swift cubren por separado la aprobación de un lote, la edición del espesor, una revisión obsoleta, la revocación y el análisis de cierre y dimensiones.

### Resultados en el Mac de desarrollo

- El flujo automatizado de `Workspace` creó el boceto, extruyó, perforó, cambió el ancho, deshizo y rehízo. Volvió a 60 mm para guardar y reabrir, exportó STEP y STL y recuperó el sólido importado después de eliminar el STEP temporal. Un fallo de apertura o guardado conservó los cambios. Abrir otra copia con el mismo identificador revocó la sesión MCP.
- `tests/stl_check.py` verificó los dos STL. Bambu Studio 02.06.00.51 laminó el STL exportado por `Workspace` sin advertencias con A1, boquilla de 0,4 mm, PLA Basic, capas de 0,20 mm y relleno del 15 %. Estimó 50 capas, 21 min 23 s y 10,34 g. Falta imprimir y medir la pieza.
- La firma del ZIP extraído en una carpeta local pasó `codesign --verify --deep --strict`. En la carpeta sincronizada aparecieron atributos de Finder que impidieron esa verificación. Se abrió la ventana principal y se comprobó la inicialización de Metal. Queda pendiente recorrer los controles y diálogos de principio a fin.
- Las pruebas automáticas cubren materiales, vista explosionada, grados de libertad, dos pliegues, barras 1D, superficies y recorrido CAM. Sus menús y diálogos todavía no se han probado a mano en la app.
