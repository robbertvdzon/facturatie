// Exporteert alle facturen, contacten en PDF's uit Rompslomp naar één JSON-bestand dat je in de
// facturatie-app inleest (Instellingen → Importeren uit Rompslomp).
//
// Gebruik: log in op https://app.rompslomp.nl, open de pagina Facturen van je onderneming, open de
// ontwikkelaarsconsole (F12 → Console), plak dit hele bestand erin en druk op Enter. Na een paar
// minuten downloadt de browser `rompslomp-export-<onderneming>.json`.
//
// Het script leest alleen (GET-verzoeken met je eigen sessie) en stuurt niets naar buiten. Het
// wisselt wel tijdelijk de periode rechtsboven; aan het eind staat die weer op het oude jaar.
(async () => {
  const base = (location.pathname.match(/^\/ondernemingen\/[^/]+/) || [])[0];
  if (!base) throw new Error('Open eerst de pagina Facturen van je onderneming in Rompslomp.');
  const progress = (window.__rompslompProgress = { step: 'start', done: 0, total: 0, errors: [] });
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  const get = async (path) => {
    for (let attempt = 0; ; attempt++) {
      const response = await fetch(path, { credentials: 'include' });
      if (response.ok) return response;
      if (attempt >= 6) throw new Error(`${path}: status ${response.status}`);
      // 429 = Rompslomp remt af bij veel verzoeken achter elkaar; dan langer wachten.
      await sleep(response.status === 429 ? 15000 : 1500);
    }
  };
  const page = async (path) => new DOMParser().parseFromString(await (await get(path)).text(), 'text/html');
  const clean = (s) => (s || '').replace(/\s+/g, ' ').trim();
  const money = (s) => {
    const digits = (s || '').replace(/[^0-9,.-]/g, '');
    return digits ? Number(digits.replace(/\./g, '').replace(',', '.')) : null;
  };
  const isoDate = (s) => {
    const m = (s || '').match(/(\d{2})\/(\d{2})\/(\d{4})/);
    return m ? `${m[3]}-${m[2]}-${m[1]}` : '';
  };
  // Tekst van een element, opgesplitst op <br>.
  const segments = (el) => {
    const parts = [''];
    const walk = (node) => {
      for (const child of node.childNodes) {
        if (child.nodeType === 3) parts[parts.length - 1] += child.textContent;
        else if (child.tagName === 'BR') parts.push('');
        else walk(child);
      }
    };
    if (el) walk(el);
    return parts.map(clean).filter(Boolean);
  };
  // Waarde van een formulierveld; bij dubbele velden de eerste die is ingevuld/aangevinkt.
  const field = (doc, name) => {
    for (const el of doc.querySelectorAll(`[name="${name}"]`)) {
      if ((el.type === 'radio' || el.type === 'checkbox') && !el.checked) continue;
      const value = el.tagName === 'SELECT' ? (el.selectedOptions[0] ? el.selectedOptions[0].value : '') : el.value;
      if (clean(value)) return clean(value);
    }
    return '';
  };
  const selectText = (doc, name) => {
    const el = doc.querySelector(`select[name="${name}"]`);
    return el && el.selectedOptions[0] ? clean(el.selectedOptions[0].textContent) : '';
  };
  const postcodeCity = (s) => {
    const m = s.match(/^(\d{4}\s?[A-Za-z]{2})\s+(.+)$/);
    return m ? { postcode: m[1], city: m[2] } : null;
  };

  // --- Contacten ---------------------------------------------------------------------------
  progress.step = 'contacten';
  const contactIds = new Set();
  for (let p = 1; p < 200; p++) {
    const doc = await page(`${base}/contacten?page=${p}`);
    const before = contactIds.size;
    doc.querySelectorAll('a[href*="/contacten/"]').forEach((a) => {
      const id = a.getAttribute('href').split('?')[0].split('/contacten/')[1];
      if (/^[0-9a-f]{20,}$/.test(id || '')) contactIds.add(id);
    });
    if (contactIds.size === before) break;
  }
  const contacts = [];
  for (const id of contactIds) {
    try {
      const doc = await page(`${base}/contacten/${id}/edit`);
      const individual = field(doc, 'client[is_individual]') === 'true';
      contacts.push({
        externalId: id,
        companyName: individual ? '' : field(doc, 'client[company_name]'),
        contactName: field(doc, 'client[contact]') || (individual ? field(doc, 'client[company_name]') : ''),
        address: field(doc, 'client[address]'),
        postcode: field(doc, 'client[zipcode]'),
        city: field(doc, 'client[city]'),
        country: selectText(doc, 'client[country]') || field(doc, 'client[country]'),
        email: field(doc, 'client[contact_email]'),
        vatNumber: field(doc, 'client[vat_number]'),
        kvkNumber: field(doc, 'client[kvk_number]'),
      });
    } catch (e) {
      progress.errors.push(`contact ${id}: ${e.message}`);
    }
    await sleep(120);
  }

  // --- Factuur-id's per jaar ---------------------------------------------------------------
  progress.step = 'factuurlijst';
  const years = [...new Set([...document.querySelectorAll('a.switch_period')].map((a) => a.dataset.period))].filter(Boolean);
  const current = (clean((document.querySelector('.period-selector') || document.body).parentElement.textContent).match(/dec (\d{4})/) || [])[1];
  const invoiceIds = new Map(); // id → statuslabel uit de lijst
  for (const year of years.length ? years : [String(new Date().getFullYear())]) {
    for (const selection of ['', 'archived']) {
      for (let p = 1; p < 200; p++) {
        const doc = await page(`${base}/inkomsten?period=${year}&page=${p}${selection ? `&selection=${selection}` : ''}`);
        const before = invoiceIds.size;
        doc.querySelectorAll('a[href*="/inkomsten/"]').forEach((a) => {
          const id = a.getAttribute('href').split('?')[0].split('/inkomsten/')[1];
          if (!/^[0-9a-f]{20,}$/.test(id || '')) return;
          // Alleen het statuslabel ("Nog niet betaald", "Betaald", "Concept"), niet de hele rij.
          const row = a.closest('tr') || a;
          const label = row.querySelector('[id$="_paid_label_holder"]') || row.querySelector('.label');
          if (!invoiceIds.has(id) || label) invoiceIds.set(id, clean(label ? label.textContent : ''));
        });
        if (invoiceIds.size === before) break;
      }
    }
  }
  // Zet de periode terug zoals hij stond.
  if (current) await get(`${base}/inkomsten?period=${current}`);

  // --- Facturen ----------------------------------------------------------------------------
  progress.step = 'facturen';
  progress.total = invoiceIds.size;
  const invoices = [];
  let company = null;
  const toBase64 = (blob) => new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(String(reader.result).split(',')[1]);
    reader.onerror = () => reject(reader.error);
    reader.readAsDataURL(blob);
  });
  for (const [id, listText] of invoiceIds) {
    try {
      const show = await page(`${base}/inkomsten/${id}`);
      const paper = show.querySelector('.renderable_html');
      if (!paper) throw new Error('factuurweergave niet gevonden');
      const edit = await page(`${base}/inkomsten/${id}/edit`);

      // Regels uit het bewerkformulier (exacte aantallen en prijzen).
      const lines = [];
      for (let i = 0; i < 500; i++) {
        const prefix = `earning[invoice_lines_attributes][${i}]`;
        if (!edit.querySelector(`[name="${prefix}[description]"]`)) break;
        if (field(edit, `${prefix}[_destroy]`) === 'true' || field(edit, `${prefix}[_destroy]`) === '1') continue;
        const extra = field(edit, `${prefix}[extended_description]`);
        const vat = selectText(edit, `${prefix}[vat_type_id]`).match(/\(([\d.,]+)\s*%\)/);
        const description = clean(edit.querySelector(`[name="${prefix}[description]"]`).value);
        lines.push({
          quantity: Number(field(edit, `${prefix}[quantity]`).replace(',', '.')) || 0,
          description: extra ? `${description}\n${extra}` : description,
          unitPrice: Number(field(edit, `${prefix}[price_per_unit]`).replace(',', '.')) || 0,
          vatRate: vat ? Number(vat[1].replace(',', '.')) : 0,
        });
      }

      // Klantgegevens zoals ze op de factuur staan.
      const to = segments(paper.querySelector('.to_address'));
      const customer = { name: to[0] || '', contact: '', address: '', postcode: '', city: '', country: '' };
      const pcIndex = to.findIndex((s, i) => i > 0 && postcodeCity(s));
      if (pcIndex > 0) {
        Object.assign(customer, postcodeCity(to[pcIndex]));
        customer.country = to.slice(pcIndex + 1).join(' ');
        const middle = to.slice(1, pcIndex);
        customer.address = middle.pop() || '';
        customer.contact = middle.join(' ').replace(/^t\.?a\.?v\.?\s*/i, '');
      } else {
        customer.address = to[1] || '';
        customer.city = to.slice(2).join(' ');
      }
      const contactLink = [...show.querySelectorAll('a[href*="/contacten/"]')]
        .map((a) => a.getAttribute('href').split('?')[0].split('/contacten/')[1]).find((x) => /^[0-9a-f]{20,}$/.test(x || ''));

      const dates = [...paper.querySelectorAll('.invoice_date li')].map((li) => clean(li.textContent));
      const date = isoDate(dates.find((d) => /factuurdatum/i.test(d)) || field(edit, 'earning[date]'));
      const dueDate = isoDate(dates.find((d) => /vervaldatum/i.test(d)) || field(edit, 'earning[due_date]'));
      const number = field(edit, 'earning[invoice_number]') || (clean((paper.querySelector('.invoice_number') || {}).textContent).match(/(\d{6,})/) || [])[1] || null;
      const rowAmount = (selector) => {
        const cells = paper.querySelectorAll(`table.lines ${selector} td.currency`);
        return cells.length ? money(cells[cells.length - 1].textContent) : null;
      };
      const totalExcl = rowAmount('tr.subtotal');
      const totalIncl = rowAmount('tr.total');
      const state = clean((paper.querySelector('.state') || {}).textContent);
      const concept = !number || /concept/i.test(state) || /\bconcept\b/i.test(listText);
      const paid = /betaald/i.test(listText) && !/niet betaald|deels/i.test(listText);

      let pdfBase64 = null;
      if (!concept) {
        try {
          const blob = await (await get(`${base}/inkomsten/${id}/download`)).blob();
          if (/pdf/.test(blob.type) || blob.size > 1000) pdfBase64 = await toBase64(blob);
        } catch (e) {
          progress.errors.push(`pdf ${number}: ${e.message}`);
        }
      }

      invoices.push({
        externalId: id, number, concept, date, dueDate, contactExternalId: contactLink || '',
        customerName: customer.name, customerContact: customer.contact, customerAddress: customer.address,
        customerPostcode: customer.postcode, customerCity: customer.city, customerCountry: customer.country,
        description: field(edit, 'earning[description]') || (lines[0] ? lines[0].description.split('\n')[0] : ''),
        lines, totalExcl, totalIncl,
        totalVat: totalExcl != null && totalIncl != null ? Math.round((totalIncl - totalExcl) * 100) / 100 : null,
        // Rompslomp toont geen betaaldatum in de lijst; de vervaldatum is dan de beste schatting.
        paidOn: paid ? dueDate : null,
        pdfBase64,
      });

      // Bedrijfsgegevens van de nieuwste factuur (de lijst staat op datum, nieuwste eerst).
      if (!company) {
        const from = [...paper.querySelectorAll('.from_address li')].map((li) => clean(li.textContent)).filter(Boolean);
        const labelled = (label) => (from.find((s) => s.toLowerCase().startsWith(label)) || '').slice(label.length).replace(/^[:\s]+/, '');
        const pc = from.map(postcodeCity).find(Boolean) || { postcode: '', city: '' };
        const days = date && dueDate ? Math.round((new Date(dueDate) - new Date(date)) / 86400000) : 30;
        company = {
          name: from[0] || '', address: from[1] || '', postcode: pc.postcode, city: pc.city,
          vatNumber: labelled('btw-nummer'), kvkNumber: labelled('kvk-nummer'), phone: labelled('tel.'),
          iban: labelled('iban'), bic: labelled('bic'), paymentTermDays: days >= 0 && days <= 365 ? days : 30,
        };
      }
    } catch (e) {
      progress.errors.push(`factuur ${id}: ${e.message}`);
    }
    progress.done++;
    await sleep(250);
  }

  // --- Bestand opslaan ---------------------------------------------------------------------
  progress.step = 'opslaan';
  const result = { exportedAt: new Date().toISOString(), source: base, company, contacts, invoices };
  const blob = new Blob([JSON.stringify(result)], { type: 'application/json' });
  const url = URL.createObjectURL(blob);
  const a = Object.assign(document.createElement('a'), { href: url, download: `rompslomp-export-${base.split('/').pop()}.json` });
  document.body.append(a);
  a.click();
  a.remove();
  progress.step = 'klaar';
  progress.summary = `${invoices.length} facturen (${invoices.filter((i) => i.pdfBase64).length} met PDF), ${contacts.length} contacten, ${progress.errors.length} fouten`;
  console.log('Rompslomp-export klaar:', progress.summary, progress.errors);
  return progress.summary;
})();
