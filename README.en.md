# Push-button driver for Raspberry Pi 5

[Español](README.md) | **English**

You'll write a kernel module, use it to read GPIO17, and then detect button presses with interrupts. Each phase has its own CMake project. In your practice directory, start each phase with the driver you wrote in the previous one. If you get stuck, compare your work with the reference implementations in `kernel/fase1`, `kernel/fase2`, and `kernel/fase3`.

## Step 0 · Wire up and test the button

With the Pi powered off, connect the push button between GPIO17 and GND.

| Button terminal | Connection on the Pi | Physical pin |
| --- | --- | --- |
| One terminal | GPIO17 | 11 |
| Other terminal | GND | 6 or 9 |

Power on the Pi and run the supplied test script from the project root.

```bash
sudo apt update
sudo apt install python3-gpiozero python3-lgpio
GPIOZERO_PIN_FACTORY=lgpio /usr/bin/python3 app/probar_boton.py
```

Press and release the button several times. You should see `Presionado` (pressed) and `Suelto` (released). Once you see both, press Ctrl+C to end the test.

## Phase 1 · Write and test your first kernel module

### 1. Prepare your working directory

From the project root on the Pi, install the build tools and set up a directory for your module.

```bash
sudo apt install build-essential cmake "linux-headers-$(uname -r)"
ls -ldL "/lib/modules/$(uname -r)/build"

mkdir -p practica/kernel/fase1/src practica/app
cp -r cmake practica/
cp kernel/fase1/src/Kbuild practica/kernel/fase1/src/
cd practica/kernel/fase1
```

Work in `practica/kernel/fase1/`. Create a file named `CMakeLists.txt` there.

```cmake
cmake_minimum_required(VERSION 3.18)
project(button_driver_fase1 LANGUAGES C)

include(../../cmake/ModuloKernel.cmake)
agregar_modulo(modulo src)
```

The last line creates the `modulo` target for the source files in `src/`. When you build that target, CMake prepares an output directory and invokes Kbuild. Kbuild generates the `.ko` file using the build settings for the Pi's kernel. The rule in `src/Kbuild` names the module.

```makefile
obj-m += button_driver.o
```

This rule tells Kbuild to build `button_driver.c` as a kernel module. In phase 2, you'll also use CMake to build the application that reads the button.

### 2. Write the functions that run when the module loads and unloads

Create `src/button_driver.c` with the following two functions. Each writes a message so you can see when the kernel calls it.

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

- `module_init(button_init)` tells the kernel which function to call when it loads the module. Returning zero indicates that initialization succeeded. In phase 2, you'll return an error if the module fails to register the device.
- `module_exit(button_exit)` tells the kernel which function to call when it unloads the module. Later, you'll use it to release resources acquired during initialization.
- `pr_info()` writes to the kernel log. Use `dmesg` to read those messages.

### 3. Build, load, and unload the module

Configure the project once. `-S .` tells CMake where to find `CMakeLists.txt`, and `-B build-cmake` tells it where to put the build files. After editing the driver, run the `--build` command again.

```bash
cmake -S . -B build-cmake
cmake --build build-cmake
sudo insmod build-cmake/kbuild/modulo/button_driver.ko
lsmod | grep '^button_driver '
sudo dmesg | grep 'button_driver:' | tail -n 1
```

Check that `lsmod` lists the module and that the latest message says `modulo cargado en el kernel` (module loaded).

```bash
sudo rmmod button_driver
sudo dmesg | grep 'button_driver:' | tail -n 1
```

You should now see `modulo descargado del kernel` (module unloaded). Unload the module at the end of each test so you can load the next version.

## Phase 2 · Read the button through the driver

From your phase 1 directory, copy your source files into a new phase 2 directory.

```bash
mkdir -p ../fase2
cp -r src ../fase2/
cd ../fase2
```

Create a `CMakeLists.txt` for this phase. Start with the module and add the application when you write it in step 3.

```cmake
cmake_minimum_required(VERSION 3.18)
project(button_driver_fase2 LANGUAGES C)

include(../../cmake/ModuloKernel.cmake)
agregar_modulo(modulo src)
```

Configure this directory once with `cmake -S . -B build-cmake`. Run the commands for this phase from here.


### 1. Create a device that returns a fixed value

Continue in `src/button_driver.c`. Add these headers alongside the ones from phase 1.

```c
#include <linux/fs.h>
#include <linux/miscdevice.h>
```

Before `button_init()`, write the function that the kernel will call when a program reads the device.

```c
static ssize_t button_read(struct file *file, char __user *buf,
                           size_t len, loff_t *off)
{
    static const char mensaje[] = "1\n";

    return simple_read_from_buffer(buf, len, off,
                                   mensaje, sizeof(mensaje) - 1);
}
```

For now, the response is always the character `1` followed by a newline. `simple_read_from_buffer()` copies those bytes into the reader's buffer and advances the file position, `*off`. On the next read, the position is at the end of the message, so the function returns zero and `cat` exits.

Directly below the function, give the device a name and connect its read operation to your function.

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

When a program opens `/dev/button_driver`, the kernel finds the `button_fops` table through `.fops`. When the program reads, the kernel follows `.read` to `button_read()`.

Replace the load and unload functions from phase 1 with these two.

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

Loading the module now creates a device node in `/dev`. If registration fails, `button_init()` returns the error to the kernel. Check that the device appears and that you can read it.

```bash
cmake --build build-cmake && sudo insmod build-cmake/kbuild/modulo/button_driver.ko
ls -l /dev/button_driver
sudo cat /dev/button_driver
sudo rmmod button_driver
```

Check that `cat` prints `1` and exits. You're ready to connect that read operation to the GPIO pin.

### 2. Request GPIO17 and return its level

Find the controller for the GPIO header pins on your Pi 5. Run this command in the terminal.

```bash
grep -H '^pinctrl-rp1$' /sys/class/gpio/gpiochip*/label
```

On the Pi used for this project, the path contains `gpiochip569/label`. This driver uses global GPIO numbers. The controller's base on this Pi is 569, so GPIO17 is 569 + 17 = 586. If your base differs, use your base plus 17 in the definition below. Add it alongside the headers.

```c
#include <linux/gpio.h>

#define GPIO_BUTTON 586
```

Replace the load and unload functions again.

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

First, request the pin as an input with `GPIOF_IN`. Then register the device so a program can read it. If registration fails, you already hold the pin and must release it. On unload, remove the device first and then release the pin.

In `button_read()`, replace the fixed message declaration with these lines. Keep the `return simple_read_from_buffer(...)` you already wrote.

```c
char mensaje[] = "0\n";
int nivel = gpio_get_value_cansleep(GPIO_BUTTON);

mensaje[0] = nivel ? '1' : '0';
```

The first character now reflects the pin level at the time of the read. The pull-up holds the input high when you release the button. Pressing the button connects the pin to GND and brings the input low.

Build and load the module, then enable the internal pull-up for this test.

```bash
cmake --build build-cmake && sudo insmod build-cmake/kbuild/modulo/button_driver.ko
sudo pinctrl set 17 pu
sudo cat /dev/button_driver
```

With the button released, you should get `1`. Hold the button down and run `sudo cat /dev/button_driver` again. You should get `0`.

### 3. Detect a button press from an application

From the phase directory, create `../../app/fase_2.c`. The application assumes the button starts released and samples its state every 50 ms.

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

The condition `anterior == '1' && actual == '0'` detects the transition from released to pressed. Storing `anterior = actual` lets the next iteration see that the button was already down.

At the end of `practica/kernel/fase2/CMakeLists.txt`, add the target for this application.

```cmake
add_executable(app_fase2 ../../app/fase_2.c)
target_compile_options(app_fase2 PRIVATE -Wall -Wextra)
```

Build the whole phase. CMake picks up the change to `CMakeLists.txt` and builds the module and the application. With the module for this phase loaded, run the application.

```bash
cmake --build build-cmake
sudo ./build-cmake/app_fase2
```

The application reopens the device on each iteration so that each read starts at position zero. It can miss a press if you release the button before the next sample. In phase 3, you'll detect the electrical transition directly.

Press and hold the button. You should see `¡Botón oprimido!` (button pressed) when it goes from released to pressed. Exit with Ctrl+C and run `sudo rmmod button_driver`. Compare your application with the [phase 2 reference](app/fase_2.c).

## Phase 3 · Detect button presses with interrupts

From your phase 2 directory, copy your source files into a new phase 3 directory.

```bash
mkdir -p ../fase3
cp -r src ../fase3/
cd ../fase3
```

Create a `CMakeLists.txt` for this phase. Start with the module and add the application when you write it in step 3.

```cmake
cmake_minimum_required(VERSION 3.18)
project(button_driver_fase3 LANGUAGES C)

include(../../cmake/ModuloKernel.cmake)
agregar_modulo(modulo src)
```

Configure this directory once with `cmake -S . -B build-cmake`. Run the commands for this phase from here.


### 1. Register the interrupt

Continue editing `src/button_driver.c`. Add these headers alongside the ones you already have.

```c
#include <linux/interrupt.h>
#include <linux/gpio/consumer.h>
#include <linux/pinctrl/pinconf-generic.h>
```

Before `button_init()`, declare a variable to hold the interrupt number and write the function the kernel will call when it detects a press.

```c
static int button_irq;

static irqreturn_t button_irq_handler(int irq, void *dev_id)
{
    return IRQ_HANDLED;
}
```

For now, returning `IRQ_HANDLED` tells the kernel that the handler serviced the interrupt. In the next step, you'll add the code that notifies the application.

In phase 2, you enabled the pull-up from the terminal. Now the module will do this when it loads. At the start of `button_init()`, alongside `int ret;`, declare these two variables.

```c
struct gpio_desc *pin;
unsigned long pull_up;
```

**Set the idle level.** Insert this code after `gpio_request_one()` succeeds and before `misc_register()`.

```c
pin = gpio_to_desc(GPIO_BUTTON);
pull_up = pinconf_to_config_packed(PIN_CONFIG_BIAS_PULL_UP, 1);
ret = gpiod_set_config(pin, pull_up);
if (ret < 0) {
    gpio_free(GPIO_BUTTON);
    return ret;
}
```

The first line gets a descriptor for the pin you requested. The second prepares the setting that enables its internal pull-up resistor. The third applies that setting to the pin. The input now stays high while the button is released, and pressing it produces the falling edge you want to detect.

**Get the interrupt number for the pin.** Add this block immediately after the previous one.

```c
button_irq = gpio_to_irq(GPIO_BUTTON);
if (button_irq < 0) {
    gpio_free(GPIO_BUTTON);
    return button_irq;
}
```

`button_irq` holds the number Linux uses to identify interrupts from this GPIO. A negative result means the lookup failed. In that case, release the pin and return the error to stop the module from loading.

**Connect the interrupt to your handler.** Add this block next.

```c
ret = request_irq(button_irq, button_irq_handler, IRQF_TRIGGER_FALLING,
                  "button_driver_irq", NULL);
if (ret) {
    gpio_free(GPIO_BUTTON);
    return ret;
}
```

With `IRQF_TRIGGER_FALLING`, a high-to-low transition causes the kernel to call `button_irq_handler()`. The label `button_driver_irq` lets you find this interrupt when you test it.

**Release the resources you acquired.** Replace the end of `button_init()`, from `misc_register()` through the final `return`, with this block.

```c
ret = misc_register(&button_dev);
if (ret) {
    free_irq(button_irq, NULL);
    gpio_free(GPIO_BUTTON);
}
return ret;
```

If device registration fails, the interrupt handler is already active. `free_irq()` removes it before you release the pin. Use that same order when unloading the module after a successful load. Replace `button_exit()` with this function.

```c
static void __exit button_exit(void)
{
    misc_deregister(&button_dev);
    free_irq(button_irq, NULL);
    gpio_free(GPIO_BUTTON);
}
```

Build and load this version. With the button released, check the interrupt counter.

```bash
cmake --build build-cmake && sudo insmod build-cmake/kbuild/modulo/button_driver.ko
grep button_driver_irq /proc/interrupts
```

Press the button and repeat the last command. The IRQ count should increase. Unload the module with `sudo rmmod button_driver`.

### 2. Deliver a button press to a waiting reader

Add these headers at the top of the file.

```c
#include <linux/atomic.h>
#include <linux/wait.h>
#include <linux/uaccess.h>
```

Below `static int button_irq;`, add a counter and a wait queue. Replace the previous handler with the one shown here.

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

On each falling edge, the handler increments the counter before waking the readers. By the time a reader wakes up, it can already see that the counter has changed.

Immediately after `button_read()`, add a second read function for events. It records the current counter value and waits for it to change.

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

If the counter is 4 when the read starts, `wait_event_interruptible()` lets the reader sleep until the value changes. Pressing the button increments the counter to 5 and wakes the reader. Then `put_user()` copies a `P` into the application's buffer, and `return 1` reports that one byte was delivered. Each new read takes a fresh counter value and waits for the next change.

After `button_events_read()` and before `button_init()`, add the second device. Keep the first one so you can still read the pin level.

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

Each device name in `/dev` now points to its own read function. To register both devices, replace the end of `button_init()` starting at the line that registers `button_dev`.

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

If the second registration fails, remove the first device as well because it was already registered. For a normal unload, replace `button_exit()` with this version.

```c
static void __exit button_exit(void)
{
    misc_deregister(&button_events_dev);
    misc_deregister(&button_dev);
    free_irq(button_irq, NULL);
    gpio_free(GPIO_BUTTON);
}
```

Build the module and request a single byte from the event device.

```bash
cmake --build build-cmake && sudo insmod build-cmake/kbuild/modulo/button_driver.ko
sudo head -c 1 /dev/button_events
```

The command should wait. Press the button and you should see a `P`. To check the pin level while the command is waiting, run `sudo cat /dev/button_driver` in another terminal.

### 3. Write an application that waits for button presses

From the phase directory, create `../../app/fase_3.c`. Open the event device and wait for a press on each iteration.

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

The call to `read()` waits inside `button_events_read()`. When the driver copies the `P`, the application receives that character in `aviso`, and `cantidad` is 1. The loop prints the message and waits again.

At the end of `practica/kernel/fase3/CMakeLists.txt`, add the target for this application.

```cmake
add_executable(app_fase3 ../../app/fase_3.c)
target_compile_options(app_fase3 PRIVATE -Wall -Wextra)
```

Build the whole phase. CMake picks up the change to `CMakeLists.txt` and builds the module and the application. With the module for this phase loaded, run the application.

```bash
cmake --build build-cmake
sudo ./build-cmake/app_fase3
```

Press the button several times and watch for the message. Exit with Ctrl+C and run `sudo rmmod button_driver`. Compare your application with the [phase 3 reference](app/fase_3.c).

## Build a reference implementation

Each reference implementation has its own `CMakeLists.txt`. Choose the directory for the phase you want to test. For example, to build and test phase 2, run these commands from the repository root.

```bash
cd kernel/fase2
cmake -S . -B build-cmake
cmake --build build-cmake
sudo insmod build-cmake/kbuild/modulo/button_driver.ko
sudo pinctrl set 17 pu
sudo ./build-cmake/app_fase2
```

Exit the application with Ctrl+C and unload the module with `sudo rmmod button_driver` before trying another phase.

| Directory | Build output |
| --- | --- |
| `kernel/fase1/` | Module for testing load and unload |
| `kernel/fase2/` | GPIO17 state module and `app_fase2` |
| `kernel/fase3/` | Interrupt-driven module and `app_fase3` |

You can also run `make` in any phase directory to build its module with the supplied Makefile. The resulting module is in `build/`.
