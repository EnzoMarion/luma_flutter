// Web Bluetooth bridge. requestDevice must run in the original click gesture.
window.lumaBle = (() => {
  let device = null;
  let characteristic = null;
  let disconnected = null;
  return {
    supported: () => !!navigator.bluetooth && window.isSecureContext,
    onDisconnected: (callback) => { disconnected = callback; },
    request: async (legacy, rgb, write) => {
      if (!navigator.bluetooth || !window.isSecureContext) {
        throw new Error('Bluetooth Web nécessite Chrome ou Edge sur une page HTTPS.');
      }
      // This call is intentionally before the first await.
      const chosen = await navigator.bluetooth.requestDevice({
        filters: [{namePrefix: 'Luma'}],
        optionalServices: [legacy, rgb],
      });
      device = chosen;
      device.addEventListener('gattserverdisconnected', () => {
        characteristic = null;
        if (disconnected) disconnected();
      });
      try {
        const server = await chosen.gatt.connect();
        let service, hardware;
        try {
          service = await server.getPrimaryService(rgb);
          hardware = 'rgb';
        } catch (_) {
          service = await server.getPrimaryService(legacy);
          hardware = 'max7219';
        }
        characteristic = await service.getCharacteristic(write);
        return JSON.stringify({id: chosen.id, name: chosen.name || 'Panneau Luma', hardware});
      } catch (error) {
        if (chosen.gatt.connected) chosen.gatt.disconnect();
        characteristic = null;
        throw error;
      }
    },
    write: async (bytes, live) => {
      if (!characteristic || !device?.gatt?.connected) {
        throw new Error('Panneau déconnecté.');
      }
      if (live && characteristic.properties.writeWithoutResponse) {
        await characteristic.writeValueWithoutResponse(bytes);
      } else if (characteristic.writeValueWithResponse) {
        await characteristic.writeValueWithResponse(bytes);
      } else {
        await characteristic.writeValue(bytes);
      }
    },
    disconnect: () => {
      characteristic = null;
      if (device?.gatt?.connected) device.gatt.disconnect();
      device = null;
    },
  };
})();
