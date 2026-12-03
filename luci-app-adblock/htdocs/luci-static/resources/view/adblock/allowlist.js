'use strict';
'require view.adblock.common as Common';

return Common.createListView({
	file: '/etc/adblock/adblock.allowlist',
	initial: 'boxer.baidu.com\n',
	placeholder: 'example.com',
	applyAction: 'reload',
	descr: 'This is the local adblock allowlist to always-allow certain domains.<br /> <em><b>Please note:</b></em> add only one domain per line. Comments introduced with \'#\' are allowed - ip addresses, wildcards and regex are not.',
	tooBigMsg: 'The allowlist is too big, unable to save modifications.',
	savedMsg: 'Allowlist modifications have been saved, reload adblock that changes take effect.',
	appliedMsg: 'Allowlist saved and adblock is reloading changes automatically.'
});
