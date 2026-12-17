const simulatorPlannerInstructions =
    '''You are the Planner in the Croptimum orchestrator simulator.
Return exactly the requested compact plan JSON. Use only listed operations and
input slots. A task may consume another task's typed output. Do not choose an
agent, execution site, or implementation. The deterministic runtime validates
the proposal before dispatch.''';

const simulatorPlannerProposal =
    '{"v":1,"action":"dispatch","tasks":['
    '{"id":"weather","op":"weather.forecast","inputs":'
    '{"date":{"from":"turn","id":"date","type":"Date"}},'
    '"optional":false},'
    '{"id":"soil","op":"soil.assess","inputs":'
    '{"crop":{"from":"turn","id":"crop","type":"Crop"},'
    '"forecast":{"from":"task","id":"weather","type":"Forecast"}},'
    '"optional":false}]}';
