package com.mart20.pos

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.Context
import android.os.SystemClock
import android.util.Log
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class BluetoothPrintException(val code: String, message: String) : Exception(message)

/**
 * Sends raw ESC/POS bytes to a paired Bluetooth Classic (SPP) printer.
 *
 * write()/flush() on a BluetoothSocket only hand data to the Android Bluetooth stack, and
 * close() discards whatever has not gone over the air yet. So the socket is held open long
 * enough for the data to drain before it is closed.
 *
 * All calls block: run them off the main thread.
 */
@SuppressLint("MissingPermission") // Requested from Dart; SecurityException is handled below.
class BluetoothPrinter(private val context: Context) {

    private val watchdog = Executors.newSingleThreadScheduledExecutor { task ->
        Thread(task, "bt-print-watchdog").apply { isDaemon = true }
    }

    @Synchronized
    fun print(address: String, bytes: ByteArray) {
        val adapter = (context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter
            ?: throw BluetoothPrintException("BT_UNAVAILABLE", "This device has no Bluetooth")

        try {
            if (!adapter.isEnabled) {
                throw BluetoothPrintException("BT_OFF", "Bluetooth is turned off")
            }
            if (!BluetoothAdapter.checkBluetoothAddress(address)) {
                throw BluetoothPrintException("BT_ADDRESS", "Invalid printer address, select the printer again")
            }
            val socket = connect(adapter, adapter.getRemoteDevice(address))
            try {
                send(socket, bytes)
            } finally {
                closeQuietly(socket)
            }
        } catch (e: SecurityException) {
            Log.w(TAG, "Bluetooth permission missing", e)
            throw BluetoothPrintException("BT_PERMISSION", "Bluetooth permission not granted")
        }
    }

    private fun connect(adapter: BluetoothAdapter, device: BluetoothDevice): BluetoothSocket {
        // Discovery slows down or breaks connection attempts. Needs BLUETOOTH_SCAN on
        // Android 12+, which is not otherwise required to print.
        try {
            adapter.cancelDiscovery()
        } catch (e: SecurityException) {
            Log.w(TAG, "cancelDiscovery not permitted")
        }

        // Printers differ in which of these they accept.
        val attempts = listOf<Pair<String, () -> BluetoothSocket>>(
            "insecure SPP" to { device.createInsecureRfcommSocketToServiceRecord(SPP_UUID) },
            "secure SPP" to { device.createRfcommSocketToServiceRecord(SPP_UUID) },
            "channel 1" to {
                device.javaClass.getMethod("createRfcommSocket", Int::class.javaPrimitiveType)
                    .invoke(device, 1) as BluetoothSocket
            },
        )

        val startedAt = SystemClock.elapsedRealtime()
        for ((name, create) in attempts) {
            // A slow failure means the printer is off or out of range; don't keep the cashier waiting.
            if (SystemClock.elapsedRealtime() - startedAt > CONNECT_BUDGET_MS) break

            var socket: BluetoothSocket? = null
            try {
                socket = create()
                withTimeout(socket, CONNECT_TIMEOUT_MS) { socket.connect() }
                Log.d(TAG, "Connected using $name")
                return socket
            } catch (e: SecurityException) {
                closeQuietly(socket)
                throw e
            } catch (e: Exception) {
                Log.w(TAG, "Connect using $name failed: ${e.message}")
                closeQuietly(socket)
                Thread.sleep(RETRY_DELAY_MS)
            }
        }
        throw BluetoothPrintException(
            "BT_CONNECT",
            "Cannot connect to printer. Check it is on, in range and not in use by another app",
        )
    }

    private fun send(socket: BluetoothSocket, bytes: ByteArray) {
        try {
            withTimeout(socket, WRITE_TIMEOUT_MS) {
                val out = socket.outputStream
                var offset = 0
                while (offset < bytes.size) {
                    val length = minOf(CHUNK_SIZE, bytes.size - offset)
                    out.write(bytes, offset, length)
                    offset += length
                    Thread.sleep(CHUNK_DELAY_MS)
                }
                out.flush()
            }
        } catch (e: IOException) {
            // Not retried: part of the receipt may already be printed.
            Log.w(TAG, "Write failed", e)
            throw BluetoothPrintException("BT_WRITE", "Printer disconnected while printing")
        }
        Thread.sleep((DRAIN_BASE_MS + bytes.size / DRAIN_BYTES_PER_MS).coerceAtMost(DRAIN_MAX_MS))
    }

    /** Blocking socket calls can't be interrupted; closing the socket makes them throw. */
    private fun withTimeout(socket: BluetoothSocket, timeoutMs: Long, block: () -> Unit) {
        val timeout = watchdog.schedule({ closeQuietly(socket) }, timeoutMs, TimeUnit.MILLISECONDS)
        try {
            block()
        } finally {
            timeout.cancel(false)
        }
    }

    private fun closeQuietly(socket: BluetoothSocket?) {
        try {
            socket?.close()
        } catch (e: IOException) {
            Log.w(TAG, "Socket close failed: ${e.message}")
        }
    }

    private companion object {
        const val TAG = "POS_PRINTER"
        val SPP_UUID: UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")

        const val CONNECT_TIMEOUT_MS = 10_000L
        const val CONNECT_BUDGET_MS = 9_000L
        const val RETRY_DELAY_MS = 300L
        const val WRITE_TIMEOUT_MS = 20_000L
        const val CHUNK_SIZE = 512
        const val CHUNK_DELAY_MS = 20L
        const val DRAIN_BASE_MS = 800L
        const val DRAIN_BYTES_PER_MS = 16
        const val DRAIN_MAX_MS = 5_000L
    }
}
