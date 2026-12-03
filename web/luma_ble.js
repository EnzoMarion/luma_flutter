// Web Bluetooth bridge. requestDevice must run in the original click gesture.
window.lumaBle = (() => {
  let device = null;
  let characteristic = null;
  let rgbCharacteristic = null;
  let disconnected = null;
  let queue = Promise.resolve();
  return {
    supported: () => !!navigator.bluetooth && window.isSecureContext,
    onDisconnected: (callback) => { disconnected = callback; },
    request: async (legacy, rgb, write) => {
      // Web Bluetooth accepts UUID strings only in their canonical lowercase form.
      legacy = legacy.toLowerCase();
      rgb = rgb.toLowerCase();
      write = write.toLowerCase();
      // The chooser must be opened before the first await to keep user activation.
      let choice;
      try {
        if (!navigator.bluetooth || !window.isSecureContext) {
          return JSON.stringify({error: 'Bluetooth Web indisponible. Ouvrez le site HTTPS dans Chrome sur Android ou Chrome/Edge sur ordinateur.'});
        }
        choice = navigator.bluetooth.requestDevice({
          filters: [{services: [rgb]}, {services: [legacy]}],
        });
      } catch (error) {
        return JSON.stringify({error: error.message || String(error)});
      }
      let chosen;
      try {
        chosen = await choice;
      } catch (error) {
        return JSON.stringify({error: error.name === 'NotFoundError'
          ? 'Aucun panneau sélectionné. Vérifiez le Bluetooth, la localisation et que l’ESP32 est allumé.'
          : error.message || String(error)});
      }
      device = chosen;
      device.addEventListener('gattserverdisconnected', () => {
        characteristic = null;
        rgbCharacteristic = null;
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
        if (hardware === 'rgb') {
          try {
            rgbCharacteristic = await service.getCharacteristic('7a2f0022-cb86-4b6d-8f78-38d24b9e1940');
          } catch (_) {
            rgbCharacteristic = null; // Firmware antérieur : commandes standard disponibles.
          }
        }
        return JSON.stringify({id: chosen.id, name: chosen.name || 'Panneau Luma', hardware});
      } catch (error) {
        if (chosen.gatt.connected) chosen.gatt.disconnect();
        characteristic = null;
        rgbCharacteristic = null;
        return JSON.stringify({error: `Connexion au panneau impossible : ${error.message || String(error)}`});
      }
    },
    write: async (bytes, live) => {
      if (!characteristic || !device?.gatt?.connected) {
        throw new Error('Panneau déconnecté.');
      }
      const target = bytes[0] === 0x22 && rgbCharacteristic ? rgbCharacteristic : characteristic;
      const job = queue.then(async () => {
        if (!device?.gatt?.connected) throw new Error('Panneau déconnecté.');
        if (live && target.properties.writeWithoutResponse) {
          await target.writeValueWithoutResponse(bytes);
        } else {
          await target.writeValueWithResponse(bytes);
        }
      });
      queue = job.catch(() => {});
      await job;
    },
    disconnect: () => {
      characteristic = null;
      rgbCharacteristic = null;
      if (device?.gatt?.connected) device.gatt.disconnect();
      device = null;
    },
  };
})();
