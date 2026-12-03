// Web Bluetooth bridge. requestDevice must run in the original click gesture.
window.lumaBle = (() => {
  let device = null;
  let characteristic = null;
  let disconnected = null;
  return {
    supported: () => !!navigator.bluetooth && window.isSecureContext,
    onDisconnected: (callback) => { disconnected = callback; },
    request: async (legacy, rgb, write) => {
      // The chooser must be opened before the first await to keep user activation.
      let choice;
      try {
        if (!navigator.bluetooth || !window.isSecureContext) {
          return JSON.stringify({error: 'Bluetooth Web indisponible. Ouvrez le site HTTPS dans Chrome sur Android ou Chrome/Edge sur ordinateur.'});
        }
        choice = navigator.bluetooth.requestDevice({
          filters: [{namePrefix: 'Luma'}],
          optionalServices: [legacy, rgb],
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
        return JSON.stringify({error: `Connexion au panneau impossible : ${error.message || String(error)}`});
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
