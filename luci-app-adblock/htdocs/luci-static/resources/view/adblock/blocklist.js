'use strict';
'require view.adblock.common as Common';

return Common.createListView({
	title: 'Edit Blocklist',
	file: '/etc/adblock/adblock.blocklist',
	placeholder: '# Custom blocked domains\nads.example.com',
	applyAction: 'reload',
	descr: 'Always block these domains and their subdomains (one domain per line, \'#\' comments supported; pasted URLs or AdGuard rules are normalized automatically).',
	tooBigMsg: 'The blocklist is too big, unable to save modifications.',
	savedMsg: 'Blocklist modifications have been saved, reload adblock that changes take effect.',
	appliedMsg: 'Blocklist saved and adblock is reloading changes automatically.'
});
