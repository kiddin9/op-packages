'use strict';
'require view.adblock.common as Common';

return Common.createListView({
	title: 'Edit Allowlist',
	file: '/etc/adblock/adblock.allowlist',
	initial: 'boxer.baidu.com\n',
	placeholder: '# Baidu App Store\nboxer.baidu.com\nexample.com',
	applyAction: 'reload',
	descr: 'Always allow these domains (one domain per line, \'#\' comments supported; pasted URLs or AdGuard rules are normalized automatically).',
	tooBigMsg: 'The allowlist is too big, unable to save modifications.',
	savedMsg: 'Allowlist modifications have been saved, reload adblock that changes take effect.',
	appliedMsg: 'Allowlist saved and adblock is reloading changes automatically.'
});
