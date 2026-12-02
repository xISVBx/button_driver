# Driver de un pulsador para Raspberry Pi 5

**Español** | [English](README.en.md)

Vas a escribir un módulo del kernel, agregarle una lectura de GPIO17 y, por último, detectar pulsaciones mediante interrupciones. Cada fase tiene su propio proyecto CMake. En la carpeta de práctica empezarás cada fase a partir del driver que escribiste en la anterior. Las carpetas `kernel/fase1`, `kernel/fase2` y `kernel/fase3` contienen el resultado de cada fase para consultar si te trabas.

## Paso 0 · Conectar y probar el pulsador

Con la Pi apagada, conecta el pulsador entre GPIO17 y GND.

| Contacto del pulsador | Conexión en la Pi | Pin físico |
| --- | --- | --- |
| Un contacto | GPIO17 | 11 |
| El otro contacto | GND | 6 o 9 |

Enciende la Pi y, desde la raíz del proyecto, ejecuta el script que viene preparado.

```bash
sudo apt update
sudo apt install python3-gpiozero python3-lgpio
GPIOZERO_PIN_FACTORY=lgpio /usr/bin/python3 app/probar_boton.py
```

Pulsa y suelta el botón varias veces. Debes ver `Presionado` y `Suelto`. Cuando funcione, cierra la prueba con Ctrl+C.

## Fase 1 · Escribir y probar tu primer módulo

### 1. Prepara la carpeta de trabajo

Desde la raíz del proyecto en la Pi, instala las herramientas y prepara una carpeta con los archivos de compilación.

```bash
sudo apt install build-essential cmake "linux-headers-$(uname -r)"
ls -ldL "/lib/modules/$(uname -r)/build"

mkdir -p practica/kernel/fase1/src practica/app
cp -r cmake practica/
cp kernel/fase1/src/Kbuild practica/kernel/fase1/src/
cd practica/kernel/fase1
```

Trabaja desde `practica/kernel/fase1/`. Crea allí un archivo llamado `CMakeLists.txt`.

```cmake
cmake_minimum_required(VERSION 3.18)
project(button_driver_fase1 LANGUAGES C)

include(../../cmake/ModuloKernel.cmake)
agregar_modulo(modulo src)
```

La última línea crea el objetivo `modulo` para los fuentes de `src/`. Al compilarlo, CMake prepara una carpeta de salida e invoca Kbuild, que genera el `.ko` con las opciones del kernel de la Pi. Puedes ver qué módulo construye en `src/Kbuild`.

```makefile
obj-m += button_driver.o
```

Esta regla indica a Kbuild que compile `button_driver.c` como módulo. En la fase 2 también usarás CMake para compilar la aplicación que lee el botón.

### 2. Escribe las funciones de carga y descarga

Crea `src/button_driver.c` con estas dos funciones. Cada una escribe un mensaje para que puedas comprobar cuándo la ejecuta el kernel.

```c
#include <linux/init.h>
#include <linux/module.h>
#include <linux/kernel.h>

static int __init button_init(void)
{
    pr_info("button_driver: modulo cargado en el kernel\n");
    return 0;
}

static void __exit button_exit(void)
{
    pr_info("button_driver: modulo descargado del kernel\n");
}

module_init(button_init);
module_exit(button_exit);
MODULE_LICENSE("GPL");
```

- `module_init(button_init)` indica qué función debe ejecutar el kernel al cargar el módulo. `return 0` confirma que la inicialización tuvo éxito. En la fase 2 vas a devolver un error si el módulo no logra registrar el dispositivo.
- `module_exit(button_exit)` indica qué función debe ejecutar al descargarlo. Más adelante vas a usarla para liberar lo que reservaste durante la carga.
- `pr_info()` escribe en el registro del kernel. Por eso vas a buscar los mensajes con `dmesg`.

### 3. Compila, carga y descarga

Configura el proyecto una vez. `-S .` indica dónde está tu `CMakeLists.txt` y `-B build-cmake` indica dónde guardar la compilación. Cada vez que edites el driver, vuelve a ejecutar la línea con `--build`.

```bash
cmake -S . -B build-cmake
cmake --build build-cmake
sudo insmod build-cmake/kbuild/modulo/button_driver.ko
lsmod | grep '^button_driver '
sudo dmesg | grep 'button_driver:' | tail -n 1
```

Comprueba que `lsmod` muestra el módulo y que el último mensaje dice `modulo cargado en el kernel`.

```bash
sudo rmmod button_driver
sudo dmesg | grep 'button_driver:' | tail -n 1
```

Ahora debe aparecer `modulo descargado del kernel`. En adelante, descarga el módulo después de cada prueba para poder cargar la versión siguiente.

## Fase 2 · Leer el pulsador desde el driver

Desde la carpeta de la fase 1, crea la fase 2 con una copia de tus fuentes.

```bash
mkdir -p ../fase2
cp -r src ../fase2/
cd ../fase2
```

Crea el `CMakeLists.txt` de esta fase. Empieza con el módulo y agrega la aplicación cuando la escribas en el paso 3.

```cmake
cmake_minimum_required(VERSION 3.18)
project(button_driver_fase2 LANGUAGES C)

include(../../cmake/ModuloKernel.cmake)
agregar_modulo(modulo src)
```

Configura esta carpeta una vez con `cmake -S . -B build-cmake`. Ejecuta los comandos de la fase desde aquí.


### 1. Crea un dispositivo que devuelva un valor fijo

Sigue en `src/button_driver.c`. Agrega estas cabeceras junto a las de la fase 1.

```c
#include <linux/fs.h>
#include <linux/miscdevice.h>
```

Antes de `button_init()`, escribe la función que se ejecutará al leer el dispositivo.

```c
static ssize_t button_read(struct file *file, char __user *buf,
                           size_t len, loff_t *off)
{
    static const char mensaje[] = "1\n";

    return simple_read_from_buffer(buf, len, off,
                                   mensaje, sizeof(mensaje) - 1);
}
```

Por ahora, la respuesta siempre es el texto `1` seguido de un salto de línea. `simple_read_from_buffer()` copia esos bytes al búfer de quien lee y avanza la posición `*off`. En la siguiente lectura ya llegó al final, así que devuelve cero y `cat` termina.

Justo debajo, dale un nombre al dispositivo y asocia la operación de lectura a tu función.

```c
static const struct file_operations button_fops = {
    .owner = THIS_MODULE,
    .read = button_read,
};

static struct miscdevice button_dev = {
    .minor = MISC_DYNAMIC_MINOR,
    .name = "button_driver",
    .fops = &button_fops,
};
```

Al abrir `/dev/button_driver`, el kernel encuentra la tabla `button_fops` a través de `.fops`. Al leer, sigue `.read` hasta `button_read()`.

Reemplaza las funciones de carga y descarga de la fase 1 por estas dos.

```c
static int __init button_init(void)
{
    return misc_register(&button_dev);
}

static void __exit button_exit(void)
{
    misc_deregister(&button_dev);
}
```

Ahora la carga tiene un resultado visible en `/dev`. Si el registro falla, el código de error llega al kernel a través del `return`. Comprueba que el dispositivo aparece y que puedes leerlo.

```bash
cmake --build build-cmake && sudo insmod build-cmake/kbuild/modulo/button_driver.ko
ls -l /dev/button_driver
sudo cat /dev/button_driver
sudo rmmod button_driver
```

Comprueba que `cat` imprime `1` y termina. Ya puedes probar la lectura del dispositivo con el GPIO.

### 2. Reserva GPIO17 y devuelve su nivel

Identifica el controlador de los pines del conector en tu Pi 5. Desde la terminal ejecuta este comando.

```bash
grep -H '^pinctrl-rp1$' /sys/class/gpio/gpiochip*/label
```

En la Pi del proyecto aparece `gpiochip569/label`. La numeración global que usa este driver empieza en 569 para ese controlador, así que GPIO17 corresponde a 569 + 17 = 586. Si tu base es distinta, usa tu resultado en la definición siguiente. Agrégala junto a las cabeceras.

```c
#include <linux/gpio.h>

#define GPIO_BUTTON 586
```

Reemplaza de nuevo las funciones de carga y descarga.

```c
static int __init button_init(void)
{
    int ret;

    ret = gpio_request_one(GPIO_BUTTON, GPIOF_IN, "button_driver");
    if (ret)
        return ret;

    ret = misc_register(&button_dev);
    if (ret)
        gpio_free(GPIO_BUTTON);
    return ret;
}

static void __exit button_exit(void)
{
    misc_deregister(&button_dev);
    gpio_free(GPIO_BUTTON);
}
```

El orden importa. Primero reservas el pin como entrada con `GPIOF_IN`. Luego publicas el dispositivo para que alguien pueda leerlo. Si falla ese segundo paso, ya tienes el pin reservado y debes devolverlo. En la descarga retiras primero el dispositivo y después liberas el pin.

En `button_read()`, reemplaza la declaración del mensaje fijo por estas líneas. Conserva el `return simple_read_from_buffer(...)` que ya escribiste.

```c
char mensaje[] = "0\n";
int nivel = gpio_get_value_cansleep(GPIO_BUTTON);

mensaje[0] = nivel ? '1' : '0';
```

Ahora el primer carácter refleja el nivel del pin en el instante de la lectura. El *pull-up* mantiene la entrada en alto al soltar el botón. Al presionarlo, el contacto une el pin a GND y la entrada baja a cero.

Compila, carga y activa el *pull-up* interno para esta prueba.

```bash
cmake --build build-cmake && sudo insmod build-cmake/kbuild/modulo/button_driver.ko
sudo pinctrl set 17 pu
sudo cat /dev/button_driver
```

Con el botón suelto debes obtener `1`. Mantén presionado el botón y vuelve a ejecutar `sudo cat /dev/button_driver`. Debes obtener `0`.

### 3. Detecta una pulsación desde una app

Desde la carpeta de la fase, crea `../../app/fase_2.c`. Empieza con el botón suelto y toma una muestra cada 50 ms.

```c
#include <stdio.h>
#include <unistd.h>

int main(void)
{
    int anterior = '1';  // Suponemos que empiezas con el botón suelto.

    while (1) {
        FILE *boton = fopen("/dev/button_driver", "r");
        if (boton == NULL) {
            perror("No se pudo abrir el botón");
            return 1;
        }

        int actual = fgetc(boton);  // Lee un carácter del driver.
        fclose(boton);

        if (actual == EOF) {
            fprintf(stderr, "No se pudo leer el estado del botón\n");
            return 1;
        }

        if (anterior == '1' && actual == '0') {
            puts("¡Botón oprimido!");
        }

        anterior = actual;  // Guarda esta lectura para la próxima vuelta.
        usleep(50000);      // Espera 50 milisegundos.
    }
}
```

La condición `anterior == '1' && actual == '0'` se cumple cuando acabas de presionar el botón. Al guardar `anterior = actual`, la siguiente vuelta ya recuerda que lo tenías presionado.

Al final de `practica/kernel/fase2/CMakeLists.txt`, agrega el objetivo para esta app.

```cmake
add_executable(app_fase2 ../../app/fase_2.c)
target_compile_options(app_fase2 PRIVATE -Wall -Wextra)
```

Compila la fase completa. CMake detecta el cambio en `CMakeLists.txt` y construye el módulo y la aplicación. Con el módulo de esta fase cargado, ejecuta la app.

```bash
cmake --build build-cmake
sudo ./build-cmake/app_fase2
```

La app vuelve a abrir el dispositivo en cada vuelta para empezar a leer desde la posición cero. Una pulsación que empieza y termina entre dos muestras puede pasar inadvertida. En la fase 3 vas a detectar directamente el cambio eléctrico.

Pulsa y mantén el botón presionado. Debes ver un aviso al pasar de suelto a presionado. Sal con Ctrl+C y ejecuta `sudo rmmod button_driver`. Puedes comparar tu app con [el resultado de la fase 2](app/fase_2.c).

## Fase 3 · Detectar pulsaciones mediante interrupciones

Desde la carpeta de la fase 2, crea la fase 3 con una copia de tus fuentes.

```bash
mkdir -p ../fase3
cp -r src ../fase3/
cd ../fase3
```

Crea el `CMakeLists.txt` de esta fase. Empieza con el módulo y agrega la aplicación cuando la escribas en el paso 3.

```cmake
cmake_minimum_required(VERSION 3.18)
project(button_driver_fase3 LANGUAGES C)

include(../../cmake/ModuloKernel.cmake)
agregar_modulo(modulo src)
```

Configura esta carpeta una vez con `cmake -S . -B build-cmake`. Ejecuta los comandos de la fase desde aquí.


### 1. Registra la interrupción

Sigue editando `src/button_driver.c`. Agrega estas cabeceras junto a las que ya tienes.

```c
#include <linux/interrupt.h>
#include <linux/gpio/consumer.h>
#include <linux/pinctrl/pinconf-generic.h>
```

Antes de `button_init()`, declara dónde vas a guardar el número de la interrupción y escribe la función que el kernel llamará al detectar una pulsación.

```c
static int button_irq;

static irqreturn_t button_irq_handler(int irq, void *dev_id)
{
    return IRQ_HANDLED;
}
```

Por ahora, `IRQ_HANDLED` le indica al kernel que la interrupción se atendió. En el siguiente paso vas a agregar el código que avisa a la aplicación.

En la fase 2 activaste el *pull-up* desde la terminal. Ahora lo hará el módulo al cargarse. Al comienzo de `button_init()`, junto a `int ret;`, declara estas dos variables.

```c
struct gpio_desc *pin;
unsigned long pull_up;
```

**Configura el nivel de reposo.** Después de que `gpio_request_one()` tenga éxito y antes de `misc_register()`, inserta este fragmento.

```c
pin = gpio_to_desc(GPIO_BUTTON);
pull_up = pinconf_to_config_packed(PIN_CONFIG_BIAS_PULL_UP, 1);
ret = gpiod_set_config(pin, pull_up);
if (ret < 0) {
    gpio_free(GPIO_BUTTON);
    return ret;
}
```

La primera línea identifica el pin que ya reservaste. La segunda prepara la opción que activa su resistencia interna de *pull-up*. La tercera aplica esa opción al pin. Ahora el botón suelto deja la entrada en alto y una pulsación produce el cambio de alto a bajo que quieres detectar.

**Obtén la interrupción del pin.** Inmediatamente después, agrega este bloque.

```c
button_irq = gpio_to_irq(GPIO_BUTTON);
if (button_irq < 0) {
    gpio_free(GPIO_BUTTON);
    return button_irq;
}
```

`button_irq` guarda el número con el que Linux identifica las interrupciones de ese GPIO. Un resultado negativo indica que falló la consulta. En ese caso devuelves el pin y detienes la carga.

**Conecta la interrupción con tu función.** Debajo del bloque anterior, agrega este bloque.

```c
ret = request_irq(button_irq, button_irq_handler, IRQF_TRIGGER_FALLING,
                  "button_driver_irq", NULL);
if (ret) {
    gpio_free(GPIO_BUTTON);
    return ret;
}
```

Con `IRQF_TRIGGER_FALLING`, el paso de alto a bajo hace que el kernel llame a `button_irq_handler()`. La etiqueta `button_driver_irq` te permitirá encontrar esa interrupción durante la prueba.

**Libera lo que reservaste.** Reemplaza el final de `button_init()`, desde `misc_register()` hasta el último `return`, por este bloque.

```c
ret = misc_register(&button_dev);
if (ret) {
    free_irq(button_irq, NULL);
    gpio_free(GPIO_BUTTON);
}
return ret;
```

Si falla el registro del dispositivo, ya hay una interrupción activa. `free_irq()` retira el handler antes de devolver el pin. Sigue ese mismo orden al descargar una versión que se cargó correctamente. Reemplaza `button_exit()` por esta función.

```c
static void __exit button_exit(void)
{
    misc_deregister(&button_dev);
    free_irq(button_irq, NULL);
    gpio_free(GPIO_BUTTON);
}
```

Compila y carga esta versión. Con el botón suelto, consulta el contador de la interrupción.

```bash
cmake --build build-cmake && sudo insmod build-cmake/kbuild/modulo/button_driver.ko
grep button_driver_irq /proc/interrupts
```

Pulsa el botón y repite el último comando. El contador de la IRQ debe aumentar. Descarga el módulo con `sudo rmmod button_driver`.

### 2. Entrega la pulsación a quien esté esperando

Agrega estas cabeceras al inicio del archivo.

```c
#include <linux/atomic.h>
#include <linux/wait.h>
#include <linux/uaccess.h>
```

Debajo de `static int button_irq;`, agrega un contador y una cola de espera. Reemplaza el handler anterior por el que aparece aquí.

```c
static DECLARE_WAIT_QUEUE_HEAD(button_wait);
static atomic64_t button_seq = ATOMIC64_INIT(0);

static irqreturn_t button_irq_handler(int irq, void *dev_id)
{
    atomic64_inc(&button_seq);
    wake_up_interruptible(&button_wait);
    return IRQ_HANDLED;
}
```

Cada flanco incrementa el contador antes de despertar a los lectores. Así, cuando un lector despierta, ya puede comprobar que el contador cambió.

Justo después de `button_read()`, agrega una segunda función de lectura para los eventos. La lectura guarda el contador actual y espera hasta que cambie.

```c
static ssize_t button_events_read(struct file *file, char __user *buf,
                                  size_t len, loff_t *off)
{
    s64 inicial;
    int ret;

    if (len == 0)
        return 0;
    if (file->f_flags & O_NONBLOCK)
        return -EAGAIN;

    inicial = atomic64_read(&button_seq);
    ret = wait_event_interruptible(button_wait,
                                   atomic64_read(&button_seq) != inicial);
    if (ret)
        return ret;

    if (put_user('P', buf))
        return -EFAULT;
    return 1;
}
```

Si la lectura empieza con el contador en 4, `wait_event_interruptible()` deja al lector esperando hasta que cambie. Cuando presionas el botón, el handler incrementa el contador a 5 y despierta al lector. Después, `put_user()` copia una `P` al búfer de la app y `return 1` indica que se entregó un byte. Cada lectura parte del contador actual y espera el próximo cambio.

Después de `button_events_read()` y antes de `button_init()`, agrega el segundo dispositivo. Conserva el primero para seguir consultando el nivel del pin.

```c
static const struct file_operations button_events_fops = {
    .owner = THIS_MODULE,
    .read = button_events_read,
};

static struct miscdevice button_events_dev = {
    .minor = MISC_DYNAMIC_MINOR,
    .name = "button_events",
    .fops = &button_events_fops,
};
```

Ahora cada nombre de `/dev` lleva a una función distinta. Para publicar ambos, reemplaza el final de `button_init()` a partir de la línea que registra `button_dev`.

```c
ret = misc_register(&button_dev);
if (ret) {
    free_irq(button_irq, NULL);
    gpio_free(GPIO_BUTTON);
    return ret;
}

ret = misc_register(&button_events_dev);
if (ret) {
    misc_deregister(&button_dev);
    free_irq(button_irq, NULL);
    gpio_free(GPIO_BUTTON);
}
return ret;
```

Si falla el segundo registro, retiras también el primer dispositivo, que ya estaba disponible. Para la descarga normal, reemplaza `button_exit()` por esta versión.

```c
static void __exit button_exit(void)
{
    misc_deregister(&button_events_dev);
    misc_deregister(&button_dev);
    free_irq(button_irq, NULL);
    gpio_free(GPIO_BUTTON);
}
```

Compila y pide un solo byte al dispositivo de eventos.

```bash
cmake --build build-cmake && sudo insmod build-cmake/kbuild/modulo/button_driver.ko
sudo head -c 1 /dev/button_events
```

Comprueba que el comando queda esperando. Pulsa el botón y debe aparecer una `P`. Si quieres comprobar la lectura de estado mientras el comando espera, ejecuta `sudo cat /dev/button_driver` en otra terminal.

### 3. Escribe una app que espere pulsaciones

Desde la carpeta de la fase, crea `../../app/fase_3.c`. Abre el dispositivo de eventos y espera una pulsación en cada vuelta.

```c
#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>

int main(void)
{
    int fd = open("/dev/button_events", O_RDONLY);
    if (fd == -1) {
        perror("No se pudo abrir /dev/button_events");
        return 1;
    }

    puts("Esperando el botón. Usa Ctrl+C para salir.");

    while (1) {
        char aviso;
        ssize_t cantidad = read(fd, &aviso, 1);

        if (cantidad == -1) {
            perror("Error al leer el botón");
            close(fd);
            return 1;
        }
        if (cantidad == 0) {
            puts("Fin de archivo inesperado. Cerrando.");
            break;
        }

        if (aviso == 'P')
            puts("¡Botón oprimido!");
    }

    close(fd);
    return 0;
}
```

La llamada a `read()` queda esperando dentro de `button_events_read()`. Cuando el driver copia la `P`, la app recibe ese carácter en `aviso` y `cantidad` vale 1. El bucle imprime el mensaje y vuelve a esperar.

Al final de `practica/kernel/fase3/CMakeLists.txt`, agrega el objetivo para esta app.

```cmake
add_executable(app_fase3 ../../app/fase_3.c)
target_compile_options(app_fase3 PRIVATE -Wall -Wextra)
```

Compila la fase completa. CMake detecta el cambio en `CMakeLists.txt` y construye el módulo y la aplicación. Con el módulo de esta fase cargado, ejecuta la app.

```bash
cmake --build build-cmake
sudo ./build-cmake/app_fase3
```

Pulsa el botón varias veces para probar el aviso. Sal con Ctrl+C y ejecuta `sudo rmmod button_driver`. Puedes comparar tu app con [el resultado de la fase 3](app/fase_3.c).

## Compilar una fase del repositorio

Las soluciones incluyen su propio `CMakeLists.txt`. Elige la carpeta de la fase que quieras probar. Por ejemplo, para compilar y probar la fase 2 desde la raíz del repositorio, ejecuta estos comandos.

```bash
cd kernel/fase2
cmake -S . -B build-cmake
cmake --build build-cmake
sudo insmod build-cmake/kbuild/modulo/button_driver.ko
sudo pinctrl set 17 pu
sudo ./build-cmake/app_fase2
```

Sal de la aplicación con Ctrl+C y descarga el módulo con `sudo rmmod button_driver` antes de probar otra fase.

| Carpeta | Qué genera la compilación |
| --- | --- |
| `kernel/fase1/` | El módulo de carga y descarga |
| `kernel/fase2/` | El módulo de lectura de GPIO17 y `app_fase2` |
| `kernel/fase3/` | El módulo con interrupciones y `app_fase3` |

Los Makefiles de cada fase siguen disponibles con `make` y generan el módulo en `build/`.
